defmodule EctoEcho do
  @moduledoc """
  Detects repeated executions of exact Ecto SQL within logical operations.

  `observe/3` is a best-effort diagnostic. Operations are process-local and may
  be nested. Configuration is loaded when the EctoEcho application starts.
  """

  alias EctoEcho.Config
  alias EctoEcho.Operation
  alias EctoEcho.Reporter

  @doc """
  Runs a zero-argument function inside a best-effort observation boundary.

  The function runs exactly once. Its result, raise, throw, or exit is preserved.
  Invalid operation names and operation options disable observation for that call.
  """
  def observe(operation, opts \\ [], fun) when is_function(fun, 0) do
    operation_id = safe_open(operation, opts)

    try do
      result = fun.()
      safe_finish(operation_id)
      result
    after
      safe_close(operation_id)
    end
  end

  defp safe_open(operation, opts) do
    with true <- Config.enabled?(),
         :ok <- Operation.valid_name(operation),
         {:ok, config} <- Config.operation(opts) do
      Operation.open(operation, config, :observe)
    else
      _disabled -> nil
    end
  catch
    _kind, _reason -> nil
  end

  defp safe_finish(nil), do: :ok
  defp safe_finish(id), do: safe(fn -> with {:ok, report} <- Operation.finish(id), do: Reporter.publish(report) end)
  defp safe_close(nil), do: :ok
  defp safe_close(id), do: safe(fn -> Operation.close(id) end)

  defp safe(fun) do
    fun.()
  catch
    _kind, _reason -> :ok
  end
end
