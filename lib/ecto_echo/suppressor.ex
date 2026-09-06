defmodule EctoEcho.Suppressor do
  @moduledoc "A callback for narrow, reasoned suppression of complete findings."

  @callback suppress(EctoEcho.Finding.t()) :: :keep | {:suppress, String.t()}
end
