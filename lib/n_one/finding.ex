defmodule NOne.Finding do
  @moduledoc """
  A repeated query fingerprint detected inside one logical operation.
  """

  @enforce_keys [:occurrences, :fingerprint, :unique_param_sets]
  defstruct [
    :repo,
    :source,
    :fingerprint,
    :occurrences,
    :unique_param_sets,
    :parameter_pattern,
    :sample_call_site,
    :total_time,
    :timed_occurrences
  ]

  @type t :: %__MODULE__{
          repo: term(),
          source: term(),
          fingerprint: String.t(),
          occurrences: pos_integer(),
          unique_param_sets: non_neg_integer(),
          parameter_pattern: :same | :varied | :incomplete,
          sample_call_site: Exception.stacktrace_entry() | nil,
          total_time: non_neg_integer(),
          timed_occurrences: non_neg_integer()
        }
end
