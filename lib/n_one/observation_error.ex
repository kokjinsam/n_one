defmodule NOne.ObservationError do
  @moduledoc """
  Raised when NOne query instrumentation is unavailable.
  """

  defexception message:
                 "NOne query instrumentation is unavailable; configure at least one Repo and start the :n_one application"
end
