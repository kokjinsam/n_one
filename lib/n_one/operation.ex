defmodule NOne.Operation do
  @moduledoc false

  alias NOne.Config
  alias NOne.Finding
  alias NOne.Fingerprint
  alias NOne.Report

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

  def new(name, %Config{} = config, kind \\ :manual) when kind in [:manual, :phoenix] do
    %__MODULE__{
      id: make_ref(),
      name: name,
      kind: kind,
      config: config,
      started_at: System.monotonic_time()
    }
  end

  def record(%__MODULE__{} = operation, metadata) when is_map(metadata) do
    query = normalize_query(Map.get(metadata, :query, ""))
    source = Map.get(metadata, :source)
    command = Fingerprint.command(query)
    operation = %{operation | query_count: operation.query_count + 1}

    if Config.included_command?(operation.config, command) and
         not Config.ignored?(operation.config, source, query) do
      fingerprint = Fingerprint.query(query)
      group_key = {source, command, fingerprint}
      params_hash = metadata |> Map.get(:params) |> Fingerprint.params_hash()

      group =
        operation.groups
        |> Map.get(group_key, %{occurrences: 0, param_sets: MapSet.new()})
        |> Map.update!(:occurrences, &(&1 + 1))
        |> Map.update!(:param_sets, &MapSet.put(&1, params_hash))

      %{operation | groups: Map.put(operation.groups, group_key, group)}
    else
      operation
    end
  end

  def report(%__MODULE__{} = operation) do
    findings =
      operation.groups
      |> Enum.filter(fn {_key, group} ->
        group.occurrences > operation.config.max_occurrences
      end)
      |> Enum.map(fn {{source, command, fingerprint}, group} ->
        %Finding{
          source: source,
          command: command,
          fingerprint: fingerprint,
          occurrences: group.occurrences,
          unique_param_sets: MapSet.size(group.param_sets)
        }
      end)
      |> Enum.sort_by(fn finding ->
        {-finding.occurrences, inspect(finding.source), finding.command || "", finding.fingerprint}
      end)

    %Report{
      operation: operation.name,
      query_count: operation.query_count,
      findings: findings,
      started_at: operation.started_at,
      finished_at: System.monotonic_time()
    }
  end

  defp normalize_query(query) when is_binary(query), do: query
  defp normalize_query(query), do: inspect(query)
end
