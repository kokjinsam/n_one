defmodule NOne.Operation do
  @moduledoc false

  alias NOne.Config
  alias NOne.Finding
  alias NOne.Fingerprint
  alias NOne.Report

  @enforce_keys [:name, :owner_pid, :table, :config, :started_at]
  defstruct [:name, :owner_pid, :table, :config, :started_at]

  @type t :: %__MODULE__{
          name: term(),
          owner_pid: pid(),
          table: :ets.tid(),
          config: Config.t(),
          started_at: integer()
        }

  def open(name, %Config{} = config) do
    table =
      :ets.new(__MODULE__, [
        :set,
        :public,
        read_concurrency: true,
        write_concurrency: true
      ])

    :ets.insert(table, {:query_count, 0})

    %__MODULE__{
      name: name,
      owner_pid: self(),
      table: table,
      config: config,
      started_at: System.monotonic_time()
    }
  end

  def record(%__MODULE__{} = operation, metadata) when is_map(metadata) do
    do_record(operation, metadata)
  rescue
    error ->
      if open?(operation) do
        record_observation_error(operation, {:error, error, __STACKTRACE__})
      else
        :closed
      end
  end

  def record_observation_error(%__MODULE__{} = operation, error) do
    key = {:observation_error, System.unique_integer([:positive, :monotonic])}
    :ets.insert(operation.table, {key, format_error(error)})
    :ok
  rescue
    ArgumentError -> :closed
  end

  def finish(%__MODULE__{owner_pid: owner_pid} = operation) when owner_pid == self() do
    case read_entries(operation) do
      {:ok, entries} ->
        report = build_report(operation, entries)
        close(operation)
        report

      :closed ->
        raise NOne.ObservationError,
          operation: operation.name,
          errors: ["operation storage closed before the report was built"]
    end
  end

  def finish(%__MODULE__{}) do
    raise ArgumentError, "only the process that opened an NOne operation can finish it"
  end

  def close(%__MODULE__{} = operation) do
    :ets.delete(operation.table)
    :ok
  rescue
    ArgumentError -> :ok
  end

  defp do_record(operation, metadata) do
    query = normalize_query(Map.get(metadata, :query, ""))
    source = Map.get(metadata, :source)
    command = Fingerprint.command(query)

    :ets.update_counter(operation.table, :query_count, {2, 1})

    if Config.included_command?(operation.config, command) and
         not Config.ignored?(operation.config, source, query) do
      fingerprint = Fingerprint.query(query)
      group_key = {:group, source, command, fingerprint}
      params_hash = metadata |> Map.get(:params) |> Fingerprint.params_hash()

      :ets.update_counter(operation.table, group_key, {2, 1}, {group_key, 0})
      :ets.insert(operation.table, {{:params, group_key, params_hash}, true})
    end

    :ok
  end

  defp build_report(operation, entries) do
    {:query_count, query_count} = List.keyfind(entries, :query_count, 0)

    param_counts =
      Enum.reduce(entries, %{}, &count_param_set/2)

    findings =
      entries
      |> Enum.flat_map(fn
        {{:group, source, command, fingerprint} = group_key, occurrences}
        when occurrences > operation.config.max_occurrences ->
          [
            %Finding{
              source: source,
              command: command,
              fingerprint: fingerprint,
              occurrences: occurrences,
              unique_param_sets: unique_param_sets(param_counts, group_key)
            }
          ]

        _entry ->
          []
      end)
      |> Enum.sort_by(fn finding ->
        {-finding.occurrences, inspect(finding.source), finding.command || "", finding.fingerprint}
      end)

    observation_errors =
      entries
      |> Enum.flat_map(fn
        {{:observation_error, _id}, error} -> [error]
        _entry -> []
      end)
      |> Enum.sort()

    %Report{
      operation: operation.name,
      query_count: query_count,
      findings: findings,
      observation_errors: observation_errors,
      started_at: operation.started_at,
      finished_at: System.monotonic_time()
    }
  end

  defp normalize_query(query) when is_binary(query), do: query
  defp normalize_query(query), do: inspect(query)

  defp read_entries(operation) do
    {:ok, :ets.tab2list(operation.table)}
  rescue
    ArgumentError -> :closed
  end

  defp count_param_set({{:params, group_key, _params_hash}, true}, counts) do
    Map.update(counts, group_key, 1, &(&1 + 1))
  end

  defp count_param_set(_entry, counts), do: counts

  defp unique_param_sets(param_counts, group_key) do
    Map.get(param_counts, group_key, 0)
  end

  defp open?(operation) do
    :ets.info(operation.table) != :undefined
  end

  defp format_error({kind, reason}), do: Exception.format_banner(kind, reason)

  defp format_error(error) when is_binary(error), do: error

  defp format_error({kind, reason, stacktrace}) do
    Exception.format(kind, reason, stacktrace)
  end

  defp format_error(error), do: inspect(error)
end
