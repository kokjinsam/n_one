defmodule EctoEcho.Operation do
  @moduledoc false

  alias EctoEcho.CallSite
  alias EctoEcho.Config
  alias EctoEcho.Finding
  alias EctoEcho.Query
  alias EctoEcho.Report

  @operations_key {__MODULE__, :operations}
  @call_site_limit 5
  @framework_prefixes ~w(Elixir.DBConnection Elixir.Ecto Elixir.EctoEcho Elixir.Phoenix Elixir.Plug)

  defstruct [:id, :name, :kind, :config, :started_at, :test, query_count: 0, groups: %{}]

  def validate_name!(name) when is_binary(name) and byte_size(name) > 0, do: :ok
  def validate_name!(name) when is_atom(name) and name not in [nil, true, false], do: :ok

  def validate_name!(name),
    do: raise(ArgumentError, "operation name must be a non-empty string or atom, got: #{inspect(name)}")

  def open(name, %Config{} = config, kind) when kind in [:collect, :observe, :phoenix] do
    validate_name!(name)

    operation = %__MODULE__{
      id: make_ref(),
      name: name,
      kind: kind,
      config: config,
      started_at: System.monotonic_time(),
      test: EctoEcho.ExUnit.current_test()
    }

    put_operations([operation | operations()])
    operation.id
  end

  def record(measurements, metadata) when is_map(measurements) and is_map(metadata) do
    query = metadata |> Map.get(:query, "") |> normalize_query()
    source = Map.get(metadata, :source)
    prepared = Query.prepare(query, measurements, metadata)
    repo = Map.get(metadata, :repo)

    operations()
    |> Enum.map(&record_operation(&1, repo, source, query, prepared))
    |> put_operations()
  end

  defp record_operation(operation, repo, source, query, prepared) do
    operation = %{operation | query_count: operation.query_count + 1}

    if Config.excluded?(operation.config, source, query) do
      operation
    else
      key = {repo, source, prepared.identity}
      group = operation.groups |> existing_group(key, prepared) |> update_group(prepared, operation.config)
      %{operation | groups: Map.put(operation.groups, key, group)}
    end
  end

  defp existing_group(groups, key, prepared) do
    case groups do
      %{^key => existing} -> existing
      _groups -> new_group(prepared)
    end
  end

  def finish(id) when is_reference(id) do
    case operations() do
      [%__MODULE__{id: ^id} = operation | rest] ->
        put_operations(rest)
        operation |> report() |> apply_suppressor_strict(operation.config.suppressor)

      operations ->
        raise_finish_error(operations, id)
    end
  end

  def finish_automatic(id) when is_reference(id) do
    case operations() do
      [%__MODULE__{id: ^id} = operation | rest] ->
        put_operations(rest)
        {report, diagnostics} = operation |> report() |> apply_suppressor_automatic(operation.config.suppressor)
        {:completed, report, diagnostics}

      operations ->
        raise_finish_error(operations, id)
    end
  end

  defp raise_finish_error(operations, id) do
    if Enum.any?(operations, fn operation -> operation.id == id end) do
      raise ArgumentError, "EctoEcho operation boundaries must finish in last-in, first-out order"
    else
      raise ArgumentError, "EctoEcho operation is no longer open"
    end
  end

  def finish_if_open(id) do
    case Enum.find(operations(), fn operation -> operation.id == id end) do
      nil ->
        :closed

      operation ->
        close(id)
        {report, diagnostics} = operation |> report() |> apply_suppressor_automatic(operation.config.suppressor)
        {:completed, report, diagnostics}
    end
  end

  def close(id), do: operations() |> Enum.reject(fn operation -> operation.id == id end) |> put_operations()

  def close_latest(kind) do
    case Enum.find(operations(), fn operation -> operation.kind == kind end) do
      nil ->
        :closed

      operation ->
        close(operation.id)
        {:ok, operation.name}
    end
  end

  defp new_group(prepared) do
    %{
      fingerprint: prepared.fingerprint,
      occurrences: 0,
      param_sets: MapSet.new(),
      missing_params: 0,
      call_sites: %{},
      other_call_site_occurrences: 0,
      unknown_call_site_occurrences: 0,
      total_time: 0,
      timed_occurrences: 0
    }
  end

  defp update_group(group, prepared, config) do
    group
    |> Map.update!(:occurrences, &(&1 + 1))
    |> update_params(prepared.params)
    |> update_timing(prepared.total_time)
    |> update_call_site(call_site(prepared.stacktrace, config.application_modules))
  end

  defp update_params(group, {:known, hash}), do: Map.update!(group, :param_sets, &MapSet.put(&1, hash))
  defp update_params(group, :unknown), do: Map.update!(group, :missing_params, &(&1 + 1))

  defp update_timing(group, time) when is_integer(time),
    do: group |> Map.update!(:total_time, &(&1 + time)) |> Map.update!(:timed_occurrences, &(&1 + 1))

  defp update_timing(group, nil), do: group
  defp update_call_site(group, nil), do: Map.update!(group, :unknown_call_site_occurrences, &(&1 + 1))

  defp update_call_site(group, site) do
    key = {site.module, site.function, site.arity, site.file, site.line}

    cond do
      Map.has_key?(group.call_sites, key) ->
        put_in(group.call_sites[key].occurrences, group.call_sites[key].occurrences + 1)

      map_size(group.call_sites) < @call_site_limit ->
        put_in(group, [:call_sites, key], site)

      true ->
        Map.update!(group, :other_call_site_occurrences, &(&1 + 1))
    end
  end

  defp report(operation) do
    findings =
      operation.groups
      |> Enum.filter(fn {_key, group} -> group.occurrences > operation.config.max_occurrences end)
      |> Enum.map(fn {key, group} -> to_finding(operation.name, key, group) end)
      |> sort_findings()

    %Report{
      operation: operation.name,
      query_count: operation.query_count,
      findings: findings,
      suppressed_findings: [],
      started_at: operation.started_at,
      finished_at: System.monotonic_time(),
      test: operation.test
    }
  end

  defp to_finding(operation, {repo, source, identity}, group) do
    %Finding{
      id: stable_id(operation, repo, source, identity),
      repo: repo,
      source: source,
      fingerprint: group.fingerprint,
      occurrences: group.occurrences,
      unique_param_sets: MapSet.size(group.param_sets),
      parameter_pattern: parameter_pattern(group),
      call_sites: sort_call_sites(Map.values(group.call_sites)),
      other_call_site_occurrences: group.other_call_site_occurrences,
      unknown_call_site_occurrences: group.unknown_call_site_occurrences,
      total_time: group.total_time,
      timed_occurrences: group.timed_occurrences
    }
  end

  defp stable_id(operation, repo, source, identity) do
    encoded = :erlang.term_to_binary({1, operation, repo, source, identity}, [:deterministic])
    digest = :crypto.hash(:sha256, encoded)
    "EE-" <> (digest |> Base.encode16(case: :upper) |> binary_part(0, 12))
  end

  defp parameter_pattern(%{missing_params: count}) when count > 0, do: :incomplete
  defp parameter_pattern(group), do: if(MapSet.size(group.param_sets) > 1, do: :varied, else: :same)

  defp apply_suppressor_strict(report, nil), do: report

  defp apply_suppressor_strict(report, module) do
    {active, suppressed} =
      Enum.reduce(report.findings, {[], []}, fn finding, {active, suppressed} ->
        case evaluate_suppression(module, finding) do
          {:ok, :keep} -> {[finding | active], suppressed}
          {:ok, {:suppress, reason}} -> {active, [%{finding | suppression_reason: reason} | suppressed]}
          {:error, message} -> raise EctoEcho.SuppressionError, message: message
        end
      end)

    %{report | findings: sort_findings(active), suppressed_findings: sort_findings(suppressed)}
  end

  defp apply_suppressor_automatic(report, nil), do: {report, []}

  defp apply_suppressor_automatic(report, module) do
    {active, suppressed, diagnostics} =
      Enum.reduce(report.findings, {[], [], []}, fn finding, {active, suppressed, diagnostics} ->
        case evaluate_suppression(module, finding) do
          {:ok, :keep} -> {[finding | active], suppressed, diagnostics}
          {:ok, {:suppress, reason}} -> {active, [%{finding | suppression_reason: reason} | suppressed], diagnostics}
          {:error, message} -> {[finding | active], suppressed, [{:suppression_failed, message} | diagnostics]}
        end
      end)

    report = %{report | findings: sort_findings(active), suppressed_findings: sort_findings(suppressed)}
    {report, Enum.reverse(diagnostics)}
  end

  defp evaluate_suppression(module, finding) do
    case call_suppressor(module, finding) do
      {:ok, :keep} -> {:ok, :keep}
      {:ok, {:suppress, reason}} when is_binary(reason) -> validate_reason(module, reason)
      {:ok, other} -> {:error, "EctoEcho suppressor #{inspect(module)} returned invalid result: #{inspect(other)}"}
      {:failed, kind, reason} -> {:error, suppressor_failure(module, kind, reason)}
    end
  end

  defp call_suppressor(module, finding) do
    {:ok, module.suppress(finding)}
  catch
    kind, reason -> {:failed, kind, reason}
  end

  defp validate_reason(module, reason) do
    if String.trim(reason) == "",
      do: {:error, "EctoEcho suppressor #{inspect(module)} returned an empty reason"},
      else: {:ok, {:suppress, reason}}
  end

  defp suppressor_failure(module, :error, error) do
    detail = if is_exception(error), do: Exception.message(error), else: inspect(error)
    "EctoEcho suppressor #{inspect(module)} failed: #{detail}"
  end

  defp suppressor_failure(module, kind, reason), do: "EctoEcho suppressor #{inspect(module)} #{kind}: #{inspect(reason)}"

  defp sort_findings(findings) do
    Enum.sort_by(findings, fn finding ->
      {-finding.occurrences, inspect(finding.repo), inspect(finding.source), finding.fingerprint, finding.id}
    end)
  end

  defp sort_call_sites(sites) do
    Enum.sort_by(sites, fn site ->
      {-site.occurrences, inspect(site.module), Atom.to_string(site.function), site.file, site.line, site.arity}
    end)
  end

  defp call_site(stacktrace, modules) do
    Enum.find_value(stacktrace, fn
      {module, function, arity_or_args, location} when is_atom(module) and is_atom(function) and is_list(location) ->
        file = location[:file]
        line = location[:line]

        if ((usable_module?(module, modules) and file) && is_integer(line)) and line > 0 do
          %CallSite{
            module: module,
            function: function,
            arity: arity(arity_or_args),
            file: List.to_string(file),
            line: line,
            occurrences: 1
          }
        end

      _frame ->
        nil
    end)
  end

  defp usable_module?(module, []) do
    name = Atom.to_string(module)
    String.starts_with?(name, "Elixir.") and not Enum.any?(@framework_prefixes, &String.starts_with?(name, &1))
  end

  defp usable_module?(module, modules) do
    name = Atom.to_string(module)

    Enum.any?(modules, fn expected ->
      expected_name = Atom.to_string(expected)
      name == expected_name or String.starts_with?(name, expected_name <> ".")
    end)
  end

  defp arity(value) when is_integer(value) and value >= 0, do: value
  defp arity(args) when is_list(args), do: length(args)
  defp arity(_arity_or_args), do: 0
  defp normalize_query(query) when is_binary(query), do: query
  defp normalize_query(query), do: inspect(query)
  defp operations, do: Process.get(@operations_key, [])

  defp put_operations([]) do
    Process.delete(@operations_key)
    :ok
  end

  defp put_operations(operations) do
    Process.put(@operations_key, operations)
    :ok
  end
end
