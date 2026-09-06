defmodule EctoEcho.CallSite do
  @moduledoc "A sanitized source location for observed query occurrences."

  @enforce_keys [:module, :function, :arity, :file, :line, :occurrences]
  defstruct [:module, :function, :arity, :file, :line, :occurrences]

  @type t :: %__MODULE__{
          module: module(),
          function: atom(),
          arity: non_neg_integer(),
          file: String.t(),
          line: pos_integer(),
          occurrences: pos_integer()
        }
end
