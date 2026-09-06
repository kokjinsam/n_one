defmodule EctoEcho.Finding do
  @moduledoc "A repeated equivalent-SQL diagnostic for one operation."
  @enforce_keys [:id, :fingerprint, :occurrences, :unique_param_sets]
  defstruct [
    :id,
    :repo,
    :source,
    :fingerprint,
    :occurrences,
    :unique_param_sets,
    :parameter_pattern,
    :suppression_reason,
    :total_time,
    :timed_occurrences,
    call_sites: [],
    other_call_site_occurrences: 0,
    unknown_call_site_occurrences: 0
  ]

  @type t :: %__MODULE__{
          id: String.t(),
          repo: term(),
          source: term(),
          fingerprint: String.t(),
          occurrences: pos_integer(),
          unique_param_sets: non_neg_integer(),
          parameter_pattern: :same | :varied | :incomplete,
          call_sites: [EctoEcho.CallSite.t()],
          other_call_site_occurrences: non_neg_integer(),
          unknown_call_site_occurrences: non_neg_integer(),
          suppression_reason: String.t() | nil,
          total_time: non_neg_integer(),
          timed_occurrences: non_neg_integer()
        }
end
