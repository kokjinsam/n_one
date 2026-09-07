defmodule EctoEcho.CallSite do
  @moduledoc "A sanitized source location for an observed query."
  @enforce_keys [:module, :function, :arity, :file, :line]
  defstruct [:module, :function, :arity, :file, :line]

  @type t :: %__MODULE__{
          module: module(),
          function: atom(),
          arity: non_neg_integer(),
          file: String.t(),
          line: pos_integer()
        }
end
