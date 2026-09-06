defmodule NOne.ObservationError do
  @moduledoc """
  Raised when NOne query instrumentation is unavailable.
  """

  defexception [
    :report,
    message: "NOne query instrumentation is unavailable; configure at least one Repo and start the :n_one application"
  ]

  def exception(%NOne.Report{} = report) do
    %__MODULE__{message: NOne.Report.observation_error_message(report), report: report}
  end

  def exception(_options), do: %__MODULE__{}
end
