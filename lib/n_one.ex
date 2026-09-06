defmodule NOne do
  @moduledoc """
  Detects repeated Ecto query fingerprints inside process-local operation boundaries.

  `watch/3` enforces a configured violation action, while `collect/3` returns a
  report for assertions or custom handling. Nested boundaries observe the same
  queries, while work in another process remains isolated.
  """

  alias NOne.Config
  alias NOne.Instrumentation
  alias NOne.Operation
  alias NOne.Report

  require Logger

  @doc """
  Runs `fun` inside an operation and applies the configured violation action.

  Supported operation options are:

    * `:on_violation` - `:log`, `:raise`, `:telemetry`, or `:off`
    * `:max_occurrences` - allowed occurrences before a fingerprint is reported
    * `:min_parameter_variants` - required approximate parameter variants
    * `:ignore_sources` - exact Ecto source names to ignore
    * `:ignore_queries` - exact query strings or regular expressions to ignore
    * `:application_modules` - optional module namespaces for sample call sites
  """
  def watch(operation, opts \\ [], fun) when is_function(fun, 0) do
    if Config.enabled?() do
      watch_enabled(operation, opts, fun)
    else
      fun.()
    end
  end

  @doc """
  Runs `fun` inside an operation and returns `{result, report}`.

  Raises `NOne.ObservationError` when query instrumentation is unavailable.
  """
  def collect(operation, opts \\ [], fun) when is_function(fun, 0) do
    config = Config.new(opts)
    observation_token = Instrumentation.observation_token!()
    run_operation(operation, config, observation_token, fun)
  end

  @doc """
  Applies a violation action to an existing report.
  """
  def enforce!(report, opts_or_config \\ [])

  def enforce!(%Report{} = report, %Config{} = config) do
    if config.on_violation == :raise do
      cond do
        Report.indeterminate?(report) -> handle_observation_error(report, config)
        Report.violation?(report) -> handle_violation(report, config)
        true -> :ok
      end
    else
      if Report.violation?(report), do: handle_violation(report, config)
      if Report.indeterminate?(report), do: handle_observation_error(report, config)
    end

    :ok
  end

  def enforce!(%Report{} = report, opts) do
    enforce!(report, Config.new(opts))
  end

  defp watch_enabled(operation, opts, fun) do
    config = Config.new(opts)

    if Config.off?(config) do
      fun.()
    else
      observation_token = Instrumentation.observation_token!()
      {result, report} = run_operation(operation, config, observation_token, fun)
      enforce!(report, config)
      result
    end
  end

  defp run_operation(name, config, observation_token, fun) do
    operation_id = Operation.open(name, config)

    try do
      result = fun.()
      Instrumentation.ensure_observation!(observation_token)
      report = Operation.finish(operation_id)
      {result, report}
    after
      Operation.close(operation_id)
    end
  end

  defp handle_violation(report, %Config{on_violation: :log}) do
    Logger.warning("NOne confirmed repeated-query findings:\n" <> Report.message(report))
  end

  defp handle_violation(report, %Config{on_violation: :raise}) do
    raise NOne.Violation, report
  end

  defp handle_violation(report, %Config{on_violation: :telemetry}) do
    measurements = %{query_count: report.query_count, finding_count: length(report.findings)}
    metadata = %{operation: report.operation, report: report}

    :telemetry.execute([:n_one, :violation], measurements, metadata)
  end

  defp handle_violation(_report, %Config{on_violation: :off}), do: :ok

  defp handle_observation_error(report, %Config{on_violation: :log}) do
    Logger.warning("NOne indeterminate repeated-query groups:\n" <> Report.observation_error_message(report))
  end

  defp handle_observation_error(report, %Config{on_violation: :raise}) do
    raise NOne.ObservationError, report
  end

  defp handle_observation_error(report, %Config{on_violation: :telemetry}) do
    measurements = %{query_count: report.query_count, group_count: length(report.indeterminate)}
    metadata = %{operation: report.operation, report: report}

    :telemetry.execute([:n_one, :observation_error], measurements, metadata)
  end

  defp handle_observation_error(_report, %Config{on_violation: :off}), do: :ok
end
