defmodule NOne.Finding do
  @moduledoc """
  A repeated query fingerprint detected inside one logical operation.
  """

  @enforce_keys [:occurrences, :fingerprint, :unique_param_sets]
  defstruct [:source, :command, :fingerprint, :occurrences, :unique_param_sets]

  @type t :: %__MODULE__{
          source: term(),
          command: String.t() | nil,
          fingerprint: String.t(),
          occurrences: pos_integer(),
          unique_param_sets: non_neg_integer()
        }
end
