defmodule EctoEcho.Report do
  @moduledoc "Structured query observations for one logical operation."
  defstruct operation: nil,
            query_count: 0,
            findings: [],
            suppressed_findings: [],
            started_at: nil,
            finished_at: nil,
            test: nil

  @type t :: %__MODULE__{
          operation: atom() | String.t(),
          query_count: non_neg_integer(),
          findings: [EctoEcho.Finding.t()],
          suppressed_findings: [EctoEcho.Finding.t()],
          started_at: integer() | nil,
          finished_at: integer() | nil,
          test: map() | nil
        }

  def findings?(%__MODULE__{findings: findings}), do: findings != []
  def suppressed?(%__MODULE__{suppressed_findings: findings}), do: findings != []
end
