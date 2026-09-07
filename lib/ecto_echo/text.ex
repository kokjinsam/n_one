defmodule EctoEcho.Text do
  @moduledoc "Deterministic text formatting for reports and suite summaries."

  def format_report(report) do
    header =
      "EctoEcho found #{length(report.findings)} repeated-query finding(s) during #{inspect(report.operation)} across #{report.query_count} observed query occurrence(s)."

    Enum.join([header | Enum.map(report.findings, &format_finding/1)], "\n\n")
  end

  def format_finding(finding) do
    call_site = if finding.call_site, do: format_call_site(finding.call_site), else: "unavailable"

    String.trim_trailing("""
    #{finding.id}
      Repo: #{inspect(finding.repo)}
      Source: #{inspect(finding.source)}
      SQL: #{finding.query}
      Occurrences: #{finding.occurrences}
      Parameter evidence: #{finding.parameter_pattern}
      Call site: #{call_site}
    """)
  end

  defp format_call_site(site), do: "#{inspect(site.module)}.#{site.function}/#{site.arity} at #{site.file}:#{site.line}"
end
