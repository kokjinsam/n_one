defmodule NOne.Context do
  @moduledoc """
  An opaque snapshot of the NOne operations active in one process.

  Capture a context before starting child work, then attach it inside the child
  with `NOne.with_context/2` so its queries participate in the same operations.
  """

  alias NOne.Operation

  @opaque t :: %__MODULE__{operations: [Operation.t()]}
  defstruct operations: []

  @doc "Captures the operations active in the current process."
  def capture do
    NOne.Context.Process.capture()
  end

  @doc "Runs `fun` with the captured operations attached to the current process."
  def attach(%__MODULE__{operations: operations}, fun) when is_function(fun, 0) do
    NOne.Context.Process.attach(operations, fun)
  end
end
