defmodule EctoEcho.Finding do
  @moduledoc "A repeated exact-SQL diagnostic for one operation."
  @enforce_keys [:id, :query, :occurrences, :parameter_pattern]
  defstruct [:id, :repo, :source, :query, :occurrences, :parameter_pattern, :call_site, :suppression_reason]

  @type t :: %__MODULE__{
          id: String.t(),
          repo: term(),
          source: term(),
          query: String.t(),
          occurrences: pos_integer(),
          parameter_pattern: :same | :varied | :unavailable,
          call_site: EctoEcho.CallSite.t() | nil,
          suppression_reason: String.t() | nil
        }
end
