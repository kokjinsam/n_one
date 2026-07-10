defmodule NOne.Instrumentation do
  @moduledoc false

  use GenServer

  alias NOne.Config
  alias NOne.Operation
  alias NOne.Phoenix.Instrumentation

  @handler_id __MODULE__

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, :ok, name: __MODULE__)
  end

  def query_handler_installed? do
    match?({:ok, _token}, observation_token())
  end

  def observation_token do
    GenServer.call(__MODULE__, :observation_token)
  catch
    :exit, _reason -> :error
  end

  def observation_lost?({:ok, _token} = initial_token) do
    observation_token() != initial_token
  end

  def observation_lost?(:error), do: false

  @impl GenServer
  def init(:ok) do
    Config.validate_application_env!()
    query_events = Config.telemetry_events()
    phoenix_config = Config.phoenix_config()

    if phoenix_config && query_events == [] do
      raise ArgumentError, "NOne Phoenix instrumentation requires at least one configured Repo query event"
    end

    events =
      query_events
      |> Enum.concat(if phoenix_config, do: Instrumentation.events(), else: [])
      |> Enum.uniq()

    handler_config = %{
      query_events: MapSet.new(query_events),
      phoenix_config: phoenix_config
    }

    detach()

    if events != [] do
      :ok = :telemetry.attach_many(@handler_id, events, &__MODULE__.handle_event/4, handler_config)
    end

    {:ok, %{events: events, query_events: query_events, observation_token: make_ref()}}
  end

  @impl GenServer
  def handle_call(:observation_token, _from, state) do
    installed? = state.query_events != [] and Enum.all?(state.query_events, &handler_installed?/1)
    reply = if installed?, do: {:ok, state.observation_token}, else: :error
    {:reply, reply, state}
  end

  @impl GenServer
  def terminate(_reason, _state) do
    detach()
  end

  def handle_event(event, _measurements, metadata, config) do
    if MapSet.member?(config.query_events, event) do
      Enum.each(NOne.Context.Process.active_operations(), &Operation.record(&1, metadata))
    else
      Instrumentation.handle_event(event, metadata, config.phoenix_config)
    end
  catch
    kind, reason ->
      Enum.each(
        NOne.Context.Process.active_operations(),
        &Operation.record_observation_error(&1, {kind, reason})
      )
  end

  defp detach do
    :telemetry.detach(@handler_id)
  end

  defp handler_installed?(event) do
    event
    |> :telemetry.list_handlers()
    |> Enum.any?(&(&1.id == @handler_id))
  end
end
