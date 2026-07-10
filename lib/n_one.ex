defmodule NOne do
  @moduledoc """
  Detects repeated Ecto query fingerprints across explicit operation contexts.

  `watch/3` enforces a configured violation action, while `collect/3` returns a
  report for assertions or custom handling. Queries from child processes join
  an operation only when its captured context is attached with
  `with_context/2`.
  """

  alias NOne.Config
  alias NOne.Context
  alias NOne.Instrumentation
  alias NOne.Operation
  alias NOne.Report

  require Logger

  @doc """
  Runs `fun` inside an operation and applies the configured violation action.

  Supported operation options are:

    * `:on_violation` - `:log`, `:raise`, `:telemetry`, or `:off`
    * `:max_occurrences` - allowed occurrences before a fingerprint is reported
    * `:commands` - `:all` or a list such as `[:select, :update]`
    * `:ignore_sources` - exact Ecto source names to ignore
    * `:ignore_queries` - exact query strings or regular expressions to ignore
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

  Collection always fails closed with `NOne.ObservationError` if NOne cannot
  observe the operation reliably.
  """
  def collect(operation, opts \\ [], fun) when is_function(fun, 0) do
    config = Config.new(opts)
    {result, report} = run_operation(operation, config, fun)
    ensure_healthy!(report)
    {result, report}
  end

  @doc """
  Captures the operations active in the current process.

  Pass the returned context to `with_context/2` inside child processes whose
  queries should join those operations.
  """
  def capture_context do
    Context.capture()
  end

  @doc """
  Runs `fun` with a previously captured operation context attached.
  """
  def with_context(%Context{} = context, fun) when is_function(fun, 0) do
    Context.attach(context, fun)
  end

  @doc """
  Applies a violation action to an existing report.
  """
  def enforce!(report, opts_or_config \\ [])

  def enforce!(%Report{} = report, %Config{} = config) do
    if Report.healthy?(report) do
      enforce_violation(report, config)
    else
      handle_observation_error(report, config)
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
      {result, report} = run_operation(operation, config, fun)
      enforce!(report, config)
      result
    end
  end

  defp enforce_violation(report, config) do
    if Report.violation?(report) do
      handle_violation(report, config)
    end
  end

  defp run_operation(name, config, fun) do
    operation = Operation.open(name, config)
    observation_token = Instrumentation.observation_token()

    if observation_token == :error do
      Operation.record_observation_error(operation, "no NOne query handler is installed")
    end

    try do
      result = NOne.Context.Process.with_operation(operation, fun)

      if Instrumentation.observation_lost?(observation_token) do
        Operation.record_observation_error(operation, "NOne query handler was lost during the operation")
      end

      report = Operation.finish(operation)
      {result, report}
    after
      Operation.close(operation)
    end
  end

  defp ensure_healthy!(%Report{} = report) do
    if Report.healthy?(report) do
      :ok
    else
      raise NOne.ObservationError,
        operation: report.operation,
        errors: report.observation_errors
    end
  end

  defp handle_observation_error(report, %Config{on_violation: :raise}) do
    ensure_healthy!(report)
  end

  defp handle_observation_error(report, %Config{on_violation: :log}) do
    report.observation_errors
    |> Enum.map_join("\n", &"* #{&1}")
    |> then(&Logger.error("NOne observation failed during #{inspect(report.operation)}:\n#{&1}"))
  end

  defp handle_observation_error(report, %Config{on_violation: :telemetry}) do
    :telemetry.execute(
      [:n_one, :observation_error],
      %{error_count: length(report.observation_errors)},
      %{operation: report.operation, report: report}
    )
  end

  defp handle_observation_error(_report, %Config{on_violation: :off}), do: :ok

  defp handle_violation(report, %Config{on_violation: :log}) do
    report
    |> Report.message()
    |> Logger.warning()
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
end
