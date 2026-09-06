defmodule NOne.Report do
  @moduledoc """
  Query collection results for one logical operation.
  """

  defstruct operation: nil,
            query_count: 0,
            findings: [],
            indeterminate: [],
            started_at: nil,
            finished_at: nil

  @type t :: %__MODULE__{
          operation: term(),
          query_count: non_neg_integer(),
          findings: [NOne.Finding.t()],
          indeterminate: [NOne.Finding.t()],
          started_at: integer() | nil,
          finished_at: integer() | nil
        }

  @doc "Returns whether the report contains confirmed repeated-query findings."
  def violation?(%__MODULE__{findings: findings}), do: findings != []

  @doc "Returns whether missing parameter metadata prevents a conclusive result."
  def indeterminate?(%__MODULE__{indeterminate: groups}), do: groups != []

  @doc "Formats a confirmed repeated-query report for logs and assertion failures."
  def message(%__MODULE__{} = report) do
    header =
      "NOne detected #{length(report.findings)} repeated query finding(s) during " <>
        "#{inspect(report.operation)} across #{report.query_count} observed query occurrence(s) " <>
        "in #{elapsed_time(report)}."

    join_details(header, report.findings, &finding_detail/1)
  end

  @doc "Formats groups whose missing parameter metadata prevents a conclusive result."
  def observation_error_message(%__MODULE__{} = report) do
    header =
      "NOne could not determine whether #{length(report.indeterminate)} repeated query group(s) " <>
        "during #{inspect(report.operation)} met the parameter-variant threshold because parameter metadata was incomplete."

    join_details(header, report.indeterminate, &indeterminate_detail/1)
  end

  defp join_details(header, findings, formatter) do
    details = Enum.map_join(findings, "\n", formatter)

    [header, details]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end

  defp finding_detail(finding) do
    evidence =
      if finding.parameter_pattern == :varied do
        " Varied parameters are possible N+1 evidence, not proof."
      else
        ""
      end

    "* #{base_detail(finding)}#{evidence}"
  end

  defp indeterminate_detail(finding), do: "* Indeterminate: #{base_detail(finding)}"

  defp base_detail(finding) do
    repeats = finding.occurrences - 1

    "#{finding.occurrences} occurrence(s), #{repeats} repeat(s); Repo: #{inspect(finding.repo)}; " <>
      "source: #{inspect(finding.source)}; parameter pattern: #{finding.parameter_pattern} " <>
      "(#{finding.unique_param_sets} approximate known variant(s)); " <>
      "Ecto total time: #{query_time(finding)}; sample call site: #{call_site(finding.sample_call_site)}; " <>
      "query: #{finding.fingerprint}"
  end

  defp query_time(%{timed_occurrences: 0}), do: "unavailable (0 timed occurrence(s))"

  defp query_time(finding) do
    microseconds = System.convert_time_unit(finding.total_time, :native, :microsecond)
    "#{microseconds} microsecond(s) across #{finding.timed_occurrences} timed occurrence(s)"
  end

  defp elapsed_time(%{started_at: started_at, finished_at: finished_at})
       when is_integer(started_at) and is_integer(finished_at) do
    elapsed = System.convert_time_unit(finished_at - started_at, :native, :microsecond)
    "#{elapsed} microsecond(s) of operation elapsed time"
  end

  defp elapsed_time(_report), do: "an unknown operation elapsed time"

  defp call_site(nil), do: "unavailable"

  defp call_site({module, function, arity_or_args, location}) do
    file = Keyword.get(location, :file, "unknown file")
    line = Keyword.get(location, :line, "unknown line")
    "#{inspect(module)}.#{function}/#{arity(arity_or_args)} at #{file}:#{line}"
  end

  defp arity(arity) when is_integer(arity), do: arity
  defp arity(arguments) when is_list(arguments), do: length(arguments)
end
