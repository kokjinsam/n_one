defmodule EctoEcho.SuppressionError do
  @moduledoc "Raised when a configured suppressor cannot classify a finding."
  defexception [:message]
end
