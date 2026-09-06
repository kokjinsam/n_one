defmodule NOne.Operation do
  @moduledoc false

  alias NOne.Config
  alias NOne.Finding
  alias NOne.Query
  alias NOne.Report

  @operations_key {__MODULE__, :operations}
  @framework_module_prefixes [
    "Elixir.DBConnection",
    "Elixir.Ecto",
    "Elixir.NOne",
    "Elixir.Phoenix",
    "Elixir.Plug"
  ]

  @enforce_keys [:id, :name, :kind, :config, :started_at]
  defstruct [:id, :name, :kind, :config, :started_at, query_count: 0, groups: %{}]

  @type t :: %__MODULE__{
          id: reference(),
          name: term(),
          kind: :manual | :phoenix,
          config: Config.t(),
          started_at: integer(),
          query_count: non_neg_integer(),
          groups: map()
        }

  def open(name, %Config{} = config, kind \\ :manual) when kind in [:manual, :phoenix] do
    operation = %__MODULE__{
      id: make_ref(),
      name: name,
      kind: kind,
      config: config,
      started_at: System.monotonic_time()
    }

    put_operations([operation | operations()])
    operation.id
  end

  def record(measurements, metadata) when is_map(measurements) and is_map(metadata) do
    case operations() do
      [] ->
        :ok

      operations ->
        query = normalize_query(Map.get(metadata, :query, ""))
        source = Map.get(metadata, :source)

        operations = Enum.map(operations, &%{&1 | query_count: &1.query_count + 1})

        if Enum.all?(operations, &Config.ignored?(&1.config, source, query)) do
          put_operations(operations)
        else
          prepared = Query.prepare(query, measurements, metadata)
          repo = Map.get(metadata, :repo)

          operations
          |> Enum.map(&record_if_applicable(&1, repo, source, query, prepared))
          |> put_operations()
        end
    end
  end

  def finish(operation_id) when is_reference(operation_id) do
    case operations() do
      [%__MODULE__{id: ^operation_id} = operation | rest] ->
        put_operations(rest)
        report(operation)

      operations ->
        if Enum.any?(operations, &(&1.id == operation_id)) do
          raise ArgumentError, "NOne operation boundaries must finish in last-in, first-out order"
        else
          raise ArgumentError, "NOne operation is no longer open"
        end
    end
  end

  def finish_if_open(operation_id) when is_reference(operation_id) do
    operations = operations()

    case Enum.find(operations, &(&1.id == operation_id)) do
      %__MODULE__{} = operation ->
        operations
        |> Enum.reject(&(&1.id == operation_id))
        |> put_operations()

        {:ok, report(operation)}

      nil ->
        :closed
    end
  end

  def close(operation_id) when is_reference(operation_id) do
    operations()
    |> Enum.reject(&(&1.id == operation_id))
    |> put_operations()
  end

  def close_latest(kind) when kind in [:manual, :phoenix] do
    case Enum.find(operations(), &(&1.kind == kind)) do
      %__MODULE__{id: operation_id} -> close(operation_id)
      nil -> :ok
    end
  end

  defp record_if_applicable(operation, repo, source, query, prepared) do
    if Config.ignored?(operation.config, source, query) do
      operation
    else
      group_key = {repo, source, prepared.identity}

      group =
        operation.groups
        |> Map.get(group_key, new_group(prepared, operation.config))
        |> update_group(prepared, operation.config)

      %{operation | groups: Map.put(operation.groups, group_key, group)}
    end
  end

  defp new_group(prepared, config) do
    %{
      fingerprint: prepared.fingerprint,
      occurrences: 0,
      param_sets: MapSet.new(),
      missing_params: 0,
      sample_call_site: call_site(prepared.stacktrace, config.application_modules),
      total_time: 0,
      timed_occurrences: 0
    }
  end

  defp update_group(group, prepared, config) do
    group
    |> Map.update!(:occurrences, &(&1 + 1))
    |> update_params(prepared.params)
    |> update_timing(prepared.total_time)
    |> update_call_site(prepared.stacktrace, config.application_modules)
  end

  defp update_params(group, {:known, hash}), do: Map.update!(group, :param_sets, &MapSet.put(&1, hash))

  defp update_params(group, :unknown), do: Map.update!(group, :missing_params, &(&1 + 1))

  defp update_timing(group, time) when is_integer(time) do
    group
    |> Map.update!(:total_time, &(&1 + time))
    |> Map.update!(:timed_occurrences, &(&1 + 1))
  end

  defp update_timing(group, nil), do: group

  defp update_call_site(%{sample_call_site: nil} = group, stacktrace, modules),
    do: %{group | sample_call_site: call_site(stacktrace, modules)}

  defp update_call_site(group, _stacktrace, _modules), do: group

  defp report(%__MODULE__{} = operation) do
    {findings, indeterminate} =
      Enum.reduce(operation.groups, {[], []}, fn {key, group}, {findings, indeterminate} ->
        case classify(group, operation.config) do
          :finding -> {[to_finding(key, group) | findings], indeterminate}
          :indeterminate -> {findings, [to_finding(key, group) | indeterminate]}
          :none -> {findings, indeterminate}
        end
      end)

    %Report{
      operation: operation.name,
      query_count: operation.query_count,
      findings: sort_findings(findings),
      indeterminate: sort_findings(indeterminate),
      started_at: operation.started_at,
      finished_at: System.monotonic_time()
    }
  end

  defp classify(%{occurrences: occurrences}, %Config{max_occurrences: maximum}) when occurrences <= maximum, do: :none

  defp classify(_group, %Config{min_parameter_variants: 1}), do: :finding

  defp classify(group, %Config{min_parameter_variants: minimum}) do
    known_variants = MapSet.size(group.param_sets)

    cond do
      known_variants >= minimum -> :finding
      group.missing_params > 0 and known_variants + group.missing_params >= minimum -> :indeterminate
      true -> :none
    end
  end

  defp to_finding({repo, source, _identity}, group) do
    %Finding{
      repo: repo,
      source: source,
      fingerprint: group.fingerprint,
      occurrences: group.occurrences,
      unique_param_sets: MapSet.size(group.param_sets),
      parameter_pattern: parameter_pattern(group),
      sample_call_site: group.sample_call_site,
      total_time: group.total_time,
      timed_occurrences: group.timed_occurrences
    }
  end

  defp parameter_pattern(%{missing_params: count}) when count > 0, do: :incomplete

  defp parameter_pattern(%{param_sets: sets}) do
    if MapSet.size(sets) > 1, do: :varied, else: :same
  end

  defp sort_findings(findings) do
    Enum.sort_by(findings, fn finding ->
      {-finding.occurrences, inspect(finding.repo), inspect(finding.source), finding.fingerprint}
    end)
  end

  defp call_site(stacktrace, []) do
    stacktrace
    |> Enum.find(fn
      {module, _function, _arity_or_args, location} when is_atom(module) and is_list(location) ->
        application_module?(module) and Keyword.has_key?(location, :file)

      _frame ->
        false
    end)
    |> retain_call_site()
  end

  defp call_site(stacktrace, modules) do
    stacktrace
    |> Enum.find(fn
      {module, _function, _arity_or_args, location} when is_atom(module) and is_list(location) ->
        module_matches?(module, modules) and Keyword.has_key?(location, :file)

      _frame ->
        false
    end)
    |> retain_call_site()
  end

  defp retain_call_site({module, function, arguments, location}) when is_list(arguments),
    do: {module, function, length(arguments), location}

  defp retain_call_site(frame), do: frame

  defp application_module?(module) do
    name = Atom.to_string(module)

    String.starts_with?(name, "Elixir.") and
      not Enum.any?(@framework_module_prefixes, &String.starts_with?(name, &1))
  end

  defp module_matches?(module, modules) do
    module_name = Atom.to_string(module)

    Enum.any?(modules, fn expected ->
      expected_name = Atom.to_string(expected)
      module_name == expected_name or String.starts_with?(module_name, expected_name <> ".")
    end)
  end

  defp operations, do: Process.get(@operations_key, [])

  defp put_operations([]) do
    Process.delete(@operations_key)
    :ok
  end

  defp put_operations(operations) do
    Process.put(@operations_key, operations)
    :ok
  end

  defp normalize_query(query) when is_binary(query), do: query
  defp normalize_query(query), do: inspect(query)
end
