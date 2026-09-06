defmodule EctoEcho.Text do
  @moduledoc "Deterministic text formatting for reports and suite summaries."

  def format_report(report) do
    header =
      "EctoEcho found #{length(report.findings)} repeated-query finding(s) during #{inspect(report.operation)} across #{report.query_count} observed query occurrence(s)."

    Enum.join([header | Enum.map(report.findings, &format_finding/1)], "\n\n")
  end

  def format_finding(finding) do
    sites =
      case finding.call_sites do
        [] -> "  Call sites: unavailable"
        values -> "  Call sites:\n" <> Enum.map_join(values, "\n", &format_call_site/1)
      end

    String.trim_trailing("""
    #{finding.id}
      Repo: #{inspect(finding.repo)}
      Source: #{inspect(finding.source)}
      SQL: #{finding.fingerprint}
      Occurrences: #{finding.occurrences}
      Parameter evidence: #{finding.parameter_pattern} (#{finding.unique_param_sets} approximate unique set(s))
    #{sites}
      Other call-site occurrences: #{finding.other_call_site_occurrences}
      Unknown call-site occurrences: #{finding.unknown_call_site_occurrences}
      Ecto query time: #{time(finding)}
    """)
  end

  defp format_call_site(site),
    do: "    #{site.occurrences}x #{inspect(site.module)}.#{site.function}/#{site.arity} at #{site.file}:#{site.line}"

  defp time(%{timed_occurrences: 0}), do: "unavailable"

  defp time(finding),
    do:
      "#{System.convert_time_unit(finding.total_time, :native, :microsecond)} microsecond(s) across #{finding.timed_occurrences} occurrence(s)"
end
