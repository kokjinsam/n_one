defmodule EctoEcho.Application do
  @moduledoc false
  use Application

  @impl Application
  def start(_type, _args) do
    EctoEcho.Config.load!()
    Supervisor.start_link([{EctoEcho.Instrumentation, []}], strategy: :one_for_one, name: EctoEcho.Supervisor)
  end
end
