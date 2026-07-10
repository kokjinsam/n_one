defmodule NOne.Application do
  @moduledoc false

  use Application

  @impl Application
  def start(_type, _args) do
    Supervisor.start_link(
      [{NOne.Instrumentation, []}],
      strategy: :one_for_one,
      name: NOne.Supervisor
    )
  end
end
