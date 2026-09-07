defmodule EctoEcho.Instrumentation do
  @moduledoc false
  use GenServer

  @handler_id __MODULE__

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  def query_handler_installed? do
    events = EctoEcho.Config.telemetry_events()

    events != [] and
      Enum.all?(events, fn event -> Enum.any?(:telemetry.list_handlers(event), &(&1.id == @handler_id)) end)
  catch
    _kind, _reason -> false
  end

  @impl GenServer
  def init(:ok) do
    events = if EctoEcho.Config.enabled?(), do: EctoEcho.Config.telemetry_events(), else: []
    :telemetry.detach(@handler_id)

    if events != [] do
      :ok = :telemetry.attach_many(@handler_id, events, &__MODULE__.handle_event/4, nil)
    end

    {:ok, %{}}
  end

  @impl GenServer
  def terminate(_reason, _state), do: :telemetry.detach(@handler_id)

  def handle_event(_event, measurements, metadata, _config) do
    EctoEcho.Operation.record(measurements, metadata)
  catch
    _kind, _reason -> :ok
  end
end
