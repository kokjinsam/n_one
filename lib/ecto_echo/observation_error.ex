defmodule EctoEcho.ObservationError do
  @moduledoc """
  Raised when trustworthy query observation is unavailable.
  """

  defexception message:
                 "EctoEcho query instrumentation is unavailable or changed; configure at least one Repo and start :ecto_echo"
end
