defmodule EctoEcho.Reporter do
  @moduledoc false
  require Logger

  @stop [:ecto_echo, :operation, :stop]
  @aborted [:ecto_echo, :operation, :aborted]
  @diagnostic_failure [:ecto_echo, :diagnostic, :failure]

  def publish(%EctoEcho.Report{} = report) do
    measurements = %{
      query_count: report.query_count,
      finding_count: length(report.findings),
      suppressed_finding_count: length(report.suppressed_findings)
    }

    :telemetry.execute(@stop, measurements, %{report: report, operation: report.operation})

    if report.findings != [] and EctoEcho.Config.logger?() do
      try do
        report |> EctoEcho.Text.format_report() |> Logger.warning()
      catch
        kind, reason -> diagnostic_failure(report.operation, {:presentation_failed, diagnostic_message(kind, reason)})
      end
    end

    :ok
  end

  def aborted(operation, kind, reason) do
    :telemetry.execute(@aborted, %{count: 1}, %{operation: operation, kind: kind, reason: reason})
    :ok
  end

  def diagnostic_failure(operation, reason) do
    :telemetry.execute(@diagnostic_failure, %{count: 1}, %{operation: operation, reason: reason})
    :ok
  end

  defp diagnostic_message(:error, error) do
    if is_exception(error), do: Exception.message(error), else: inspect(error)
  end

  defp diagnostic_message(kind, reason), do: "#{kind}: #{inspect(reason)}"
end
