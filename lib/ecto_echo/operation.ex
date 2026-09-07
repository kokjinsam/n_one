defmodule EctoEcho.Operation do
  @moduledoc false

  alias EctoEcho.CallSite
  alias EctoEcho.Config
  alias EctoEcho.Finding
  alias EctoEcho.Report

  @operations_key {__MODULE__, :operations}
  @framework_prefixes ~w(Elixir.DBConnection Elixir.Ecto Elixir.EctoEcho Elixir.Phoenix Elixir.Plug)

  defstruct [:id, :name, :kind, :config, :started_at, :test, query_count: 0, groups: %{}]

  def valid_name(name) when is_binary(name) and byte_size(name) > 0, do: :ok
  def valid_name(name) when is_atom(name) and name not in [nil, true, false], do: :ok
  def valid_name(_name), do: :error

  def open(name, %Config{} = config, kind) when kind in [:observe, :phoenix] do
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

  def record(_measurements, metadata) when is_map(metadata) do
    query = metadata |> Map.get(:query, "") |> query_text()
    repo = Map.get(metadata, :repo)
    source = Map.get(metadata, :source)
    params = parameter_hash(metadata)
    site = call_site(Map.get(metadata, :stacktrace))

    operations()
    |> Enum.map(&record_operation(&1, repo, source, query, params, site))
    |> put_operations()
  end

  def record(_measurements, _metadata), do: :ok

  def finish(id) when is_reference(id) do
    case take_operation(id) do
      {nil, _operations} ->
        :closed

      {operation, remaining} ->
        put_operations(remaining)
        {:ok, operation |> report() |> apply_suppressor(operation.config.suppressor)}
    end
  end

  def close(id) when is_reference(id) do
    {_operation, remaining} = take_operation(id)
    put_operations(remaining)
  end

  def discard(kind) do
    operations() |> Enum.reject(&(&1.kind == kind)) |> put_operations()
  end

  defp take_operation(id) do
    operations = operations()

    case Enum.split_while(operations, &(&1.id != id)) do
      {descendants, [operation | remaining]} ->
        descendants =
          if operation.kind == :observe, do: Enum.reject(descendants, &(&1.kind == :phoenix)), else: descendants

        {operation, descendants ++ remaining}

      {_operations, []} ->
        {nil, operations}
    end
  end

  defp record_operation(operation, repo, source, query, params, site) do
    operation = %{operation | query_count: operation.query_count + 1}

    if Config.excluded?(operation.config, source, query) do
      operation
    else
      key = {repo, source, query}
      group = operation.groups |> Map.get(key, new_group(query)) |> update_group(params, site)
      %{operation | groups: Map.put(operation.groups, key, group)}
    end
  end

  defp new_group(query),
    do: %{
      query: query,
      occurrences: 0,
      first_hash: nil,
      available?: false,
      missing?: false,
      varied?: false,
      call_site: nil
    }

  defp update_group(group, params, site) do
    group
    |> Map.update!(:occurrences, &(&1 + 1))
    |> update_params(params)
    |> retain_site(site)
  end

  defp update_params(group, :unavailable), do: %{group | missing?: true}
  defp update_params(%{available?: false} = group, {:available, hash}), do: %{group | first_hash: hash, available?: true}

  defp update_params(group, {:available, hash}),
    do: if(group.first_hash == hash, do: group, else: %{group | varied?: true})

  defp retain_site(%{call_site: nil} = group, %CallSite{} = site), do: %{group | call_site: site}
  defp retain_site(group, _site), do: group

  defp report(operation) do
    findings =
      operation.groups
      |> Enum.filter(fn {_key, group} -> group.occurrences > operation.config.max_occurrences end)
      |> Enum.map(fn {{repo, source, query}, group} ->
        %Finding{
          id: stable_id(operation.name, repo, source, query),
          repo: repo,
          source: source,
          query: group.query,
          occurrences: group.occurrences,
          parameter_pattern: parameter_pattern(group),
          call_site: group.call_site
        }
      end)
      |> sort_findings()

    %Report{
      operation: operation.name,
      query_count: operation.query_count,
      findings: findings,
      started_at: operation.started_at,
      finished_at: System.monotonic_time(),
      test: operation.test
    }
  end

  defp stable_id(operation, repo, source, query) do
    encoded = :erlang.term_to_binary({2, operation, repo, source, query}, [:deterministic])
    "EE-" <> (:sha256 |> :crypto.hash(encoded) |> Base.encode16(case: :upper) |> binary_part(0, 12))
  end

  defp parameter_pattern(%{varied?: true}), do: :varied
  defp parameter_pattern(%{missing?: true}), do: :unavailable
  defp parameter_pattern(_group), do: :same

  defp apply_suppressor(report, nil), do: report

  defp apply_suppressor(report, module) do
    {active, suppressed} =
      Enum.reduce(report.findings, {[], []}, fn finding, {active, suppressed} ->
        case suppression(module, finding) do
          {:suppress, reason} -> {active, [%{finding | suppression_reason: reason} | suppressed]}
          :keep -> {[finding | active], suppressed}
        end
      end)

    %{report | findings: sort_findings(active), suppressed_findings: sort_findings(suppressed)}
  end

  defp suppression(module, finding) do
    case module.suppress(finding) do
      :keep -> :keep
      {:suppress, reason} when is_binary(reason) -> if(String.trim(reason) == "", do: :keep, else: {:suppress, reason})
      _invalid -> :keep
    end
  catch
    _kind, _reason -> :keep
  end

  defp sort_findings(findings),
    do: Enum.sort_by(findings, &{-&1.occurrences, inspect(&1.repo), inspect(&1.source), &1.query, &1.id})

  defp parameter_hash(metadata) do
    case Map.fetch(metadata, :params) do
      {:ok, nil} -> :unavailable
      {:ok, params} -> {:available, :erlang.phash2(params)}
      :error -> :unavailable
    end
  end

  defp call_site(stacktrace) when is_list(stacktrace) do
    Enum.find_value(stacktrace, fn
      {module, function, arity_or_args, location} when is_atom(module) and is_atom(function) and is_list(location) ->
        file = location[:file]
        line = location[:line]

        if ((usable_module?(module) and file) && is_integer(line)) and line > 0 do
          %CallSite{
            module: module,
            function: function,
            arity: arity(arity_or_args),
            file: List.to_string(file),
            line: line
          }
        end

      _frame ->
        nil
    end)
  end

  defp call_site(_stacktrace), do: nil

  defp usable_module?(module),
    do:
      module
      |> Atom.to_string()
      |> then(fn name ->
        String.starts_with?(name, "Elixir.") and not Enum.any?(@framework_prefixes, &String.starts_with?(name, &1))
      end)

  defp arity(value) when is_integer(value) and value >= 0, do: value
  defp arity(args) when is_list(args), do: length(args)
  defp arity(_value), do: 0
  defp query_text(query) when is_binary(query), do: query
  defp query_text(query), do: inspect(query)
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
