defmodule NOne.Report do
  @moduledoc """
  Query collection results for one logical operation.
  """

  defstruct operation: nil,
            query_count: 0,
            findings: [],
            observation_errors: [],
            started_at: nil,
            finished_at: nil

  @type t :: %__MODULE__{
          operation: term(),
          query_count: non_neg_integer(),
          findings: [NOne.Finding.t()],
          observation_errors: [String.t()],
          started_at: integer() | nil,
          finished_at: integer() | nil
        }

  @doc "Returns whether the report contains repeated-query findings."
  def violation?(%__MODULE__{findings: findings}), do: findings != []

  @doc "Returns whether query observation completed without internal errors."
  def healthy?(%__MODULE__{observation_errors: errors}), do: errors == []

  @doc "Formats a repeated-query report for logs and assertion failures."
  def message(%__MODULE__{} = report) do
    header =
      "NOne detected #{length(report.findings)} repeated query finding(s) during " <>
        "#{inspect(report.operation)} across #{report.query_count} observed query occurrence(s)."

    details =
      Enum.map_join(report.findings, "\n", fn finding ->
        source = finding.source || "unknown source"
        command = finding.command || "unknown"

        repeats = finding.occurrences - 1

        "* #{finding.occurrences} occurrence(s), #{repeats} repeat(s): #{command} on #{source} " <>
          "(#{finding.unique_param_sets} unique param set(s)): #{finding.fingerprint}"
      end)

    [header, details]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end
end
