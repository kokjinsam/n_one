defmodule NOne.ObservationError do
  @moduledoc """
  Raised when NOne cannot reliably observe an operation.
  """

  defexception [:message, :operation, errors: []]

  @impl Exception
  def exception(opts) do
    operation = Keyword.fetch!(opts, :operation)
    errors = Keyword.fetch!(opts, :errors)

    message =
      "NOne could not observe #{inspect(operation)} reliably:\n" <>
        Enum.map_join(errors, "\n", &"* #{&1}")

    %__MODULE__{message: message, operation: operation, errors: errors}
  end
end
