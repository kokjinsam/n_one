defmodule EctoEcho.Application do
  @moduledoc false

  use Application

  @impl Application
  def start(_type, _args) do
    Supervisor.start_link(
      [{EctoEcho.Instrumentation, []}],
      strategy: :one_for_one,
      max_restarts: 10,
      max_seconds: 5,
      name: EctoEcho.Supervisor
    )
  end
end
