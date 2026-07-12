defmodule NOne.Instrumentation do
  @moduledoc false

  use GenServer

  alias NOne.Config
  alias NOne.OperationStack

  @handler_id __MODULE__
  @phoenix_exception_event [:phoenix, :router_dispatch, :exception]

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, :ok, name: __MODULE__)
  end

  def query_handler_installed? do
    query_events = Config.telemetry_events()
    query_events != [] and Enum.all?(query_events, &handler_installed?/1)
  end

  def observation_token! do
    with true <- query_handler_installed?(),
         token when is_reference(token) <- call(:observation_token) do
      token
    else
      _unavailable -> raise NOne.ObservationError
    end
  end

  def ensure_observation!(observation_token) when is_reference(observation_token) do
    if observation_token!() == observation_token do
      :ok
    else
      raise NOne.ObservationError
    end
  end

  @impl GenServer
  def init(:ok) do
    Process.flag(:trap_exit, true)
    Config.validate_application_env!()
    query_events = Config.telemetry_events()

    events =
      if Config.enabled?() do
        Enum.uniq([@phoenix_exception_event | query_events])
      else
        []
      end

    handler_config = %{query_events: MapSet.new(query_events)}

    detach()

    if events != [] do
      :ok = :telemetry.attach_many(@handler_id, events, &__MODULE__.handle_event/4, handler_config)
    end

    {:ok, %{observation_token: make_ref()}}
  end

  @impl GenServer
  def handle_call(:observation_token, _from, state) do
    {:reply, state.observation_token, state}
  end

  @impl GenServer
  def terminate(_reason, _state) do
    detach()
  end

  def handle_event(event, _measurements, metadata, config) do
    cond do
      MapSet.member?(config.query_events, event) ->
        OperationStack.record(metadata)

      event == @phoenix_exception_event ->
        OperationStack.close_latest(:phoenix)

      true ->
        :ok
    end
  end

  defp detach do
    :telemetry.detach(@handler_id)
  end

  defp handler_installed?(event) do
    event
    |> :telemetry.list_handlers()
    |> Enum.any?(&(&1.id == @handler_id))
  end

  defp call(request) do
    GenServer.call(__MODULE__, request)
  catch
    :exit, _reason -> :unavailable
  end
end
