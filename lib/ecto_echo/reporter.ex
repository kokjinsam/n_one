defmodule EctoEcho.Reporter do
  @moduledoc false
  require Logger

  def publish(%EctoEcho.Report{} = report) do
    measurements = %{
      query_count: report.query_count,
      finding_count: length(report.findings),
      suppressed_finding_count: length(report.suppressed_findings)
    }

    safe(fn ->
      :telemetry.execute([:ecto_echo, :operation, :stop], measurements, %{report: report, operation: report.operation})
    end)

    if report.findings != [] and EctoEcho.Config.logger?() do
      safe(fn -> report |> EctoEcho.Text.format_report() |> Logger.warning() end)
    end

    :ok
  end

  defp safe(fun) do
    fun.()
  catch
    _kind, _reason -> :ok
  end
end
