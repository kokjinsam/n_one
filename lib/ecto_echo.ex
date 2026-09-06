defmodule EctoEcho do
  @moduledoc """
  Detects repeated executions of equivalent Ecto SQL within logical operations.

  `collect/3` returns a report without presenting it. `observe/3` publishes
  non-fatal diagnostics. Operations are process-local and may be nested.
  """

  alias EctoEcho.Config
  alias EctoEcho.Instrumentation
  alias EctoEcho.Operation

  @doc """
  Runs `fun` inside an operation and returns `{result, report}`.

  Raises `EctoEcho.ObservationError` when query instrumentation is unavailable.
  """
  def collect(operation, opts \\ [], fun) when is_function(fun, 0) do
    config = Config.new(opts)
    Operation.validate_name!(operation)
    observation_token = Instrumentation.observation_token!()
    operation_id = Operation.open(operation, config, :collect)

    try do
      result = fun.()
      Instrumentation.ensure_observation!(observation_token)
      {result, Operation.finish(operation_id)}
    after
      Operation.close(operation_id)
    end
  end

  @doc """
  Runs `fun` in an automatically reported, non-fatal observation boundary.

  Application results and failures are preserved. Diagnostic failures are
  published separately and never replace application behavior.
  """
  def observe(operation, opts \\ [], fun) when is_function(fun, 0) do
    config = Config.new(opts)
    Operation.validate_name!(operation)

    if Config.enabled?() do
      case Instrumentation.observation_token() do
        {:ok, token} -> observe_instrumented(operation, config, token, fun)
        :unavailable -> run_without_observation(operation, :instrumentation_unavailable_at_start, fun)
      end
    else
      fun.()
    end
  end

  defp observe_instrumented(operation, config, token, fun) do
    operation_id = Operation.open(operation, config, :observe)

    try do
      result = run_application(operation, fun)
      finish_observation(operation_id, operation, token)
      result
    after
      Operation.close(operation_id)
    end
  end

  defp run_application(operation, fun) do
    fun.()
  catch
    kind, reason ->
      safe_diagnostic(fn -> EctoEcho.Reporter.aborted(operation, kind, reason) end)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  defp finish_observation(operation_id, operation, token) do
    if Instrumentation.ensure_observation(token) == :ok do
      complete_automatic(operation_id, operation)
    else
      safe_diagnostic(fn -> EctoEcho.Reporter.diagnostic_failure(operation, :instrumentation_changed) end)
    end
  catch
    kind, reason ->
      diagnostic = {:reporting_failed, diagnostic_message(kind, reason)}
      safe_diagnostic(fn -> EctoEcho.Reporter.diagnostic_failure(operation, diagnostic) end)
  end

  defp complete_automatic(operation_id, operation) do
    {:completed, report, diagnostics} = Operation.finish_automatic(operation_id)

    Enum.each(diagnostics, fn diagnostic ->
      safe_diagnostic(fn -> EctoEcho.Reporter.diagnostic_failure(operation, diagnostic) end)
    end)

    EctoEcho.Reporter.publish(report)
  end

  defp run_without_observation(operation, reason, fun) do
    safe_diagnostic(fn -> EctoEcho.Reporter.diagnostic_failure(operation, reason) end)
    run_application(operation, fun)
  end

  defp safe_diagnostic(fun) do
    fun.()
  catch
    _kind, _reason -> :ok
  end

  defp diagnostic_message(:error, error) do
    if is_exception(error), do: Exception.message(error), else: inspect(error)
  end

  defp diagnostic_message(kind, reason), do: "#{kind}: #{inspect(reason)}"
end
