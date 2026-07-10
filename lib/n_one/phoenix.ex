defmodule NOne.Phoenix do
  @moduledoc """
  Observes Phoenix router dispatches as NOne operation boundaries.

  Enable the adapter with the `:phoenix` application configuration. The
  adapter uses Phoenix router-dispatch start, stop, and exception events so an
  operation closes on both successful and failed dispatches.

      config :n_one,
        repos: [MyApp.Repo],
        phoenix: [on_violation: :log, max_occurrences: 3]

  Telemetry handlers cannot propagate raised exceptions, so this adapter
  supports `:log`, `:telemetry`, and `:off`. Use `NOne.watch/3` or
  `NOne.ExUnit` when violations must raise.
  """
end
