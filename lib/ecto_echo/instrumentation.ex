defmodule EctoEcho.Instrumentation do
  @moduledoc false
  use GenServer

  alias EctoEcho.Config
  alias EctoEcho.Operation
  alias EctoEcho.Reporter

  @handler_id __MODULE__
  @phoenix_exception_event [:phoenix, :router_dispatch, :exception]

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  def query_handler_installed? do
    events = Config.telemetry_events()
    events != [] and Enum.all?(events, &handler_installed?/1)
  rescue
    _error -> false
  end

  def observation_token do
    with true <- query_handler_installed?(),
         token when is_reference(token) <- call(:observation_token),
         do: {:ok, token},
         else: (_token -> :unavailable)
  end

  def observation_token! do
    case observation_token() do
      {:ok, token} -> token
      :unavailable -> raise EctoEcho.ObservationError
    end
  end

  def ensure_observation(token) do
    case observation_token() do
      {:ok, ^token} -> :ok
      _token -> :unavailable
    end
  end

  def ensure_observation!(token) do
    if ensure_observation(token) == :ok, do: :ok, else: raise(EctoEcho.ObservationError)
  end

  @impl GenServer
  def init(:ok) do
    Process.flag(:trap_exit, true)
    Config.validate_application_env!()
    query_events = Config.telemetry_events()
    events = if Config.enabled?(), do: Enum.uniq([@phoenix_exception_event | query_events]), else: []
    :telemetry.detach(@handler_id)

    if events != [],
      do: :ok = :telemetry.attach_many(@handler_id, events, &__MODULE__.handle_event/4, MapSet.new(query_events))

    {:ok, %{observation_token: make_ref()}}
  end

  @impl GenServer
  def handle_call(:observation_token, _from, state), do: {:reply, state.observation_token, state}
  @impl GenServer
  def terminate(_reason, _state), do: :telemetry.detach(@handler_id)

  def handle_event(event, measurements, metadata, query_events) do
    cond do
      MapSet.member?(query_events, event) -> Operation.record(measurements, metadata)
      event == @phoenix_exception_event -> close_aborted_phoenix(metadata)
      true -> :ok
    end
  end

  defp close_aborted_phoenix(metadata) do
    case Operation.close_latest(:phoenix) do
      {:ok, operation} ->
        {kind, reason} = exception_details(metadata)
        safe_abort(operation, kind, reason)

      :closed ->
        :ok
    end
  end

  defp exception_details(metadata) do
    kind = Map.get(metadata, :kind, :error)
    reason = Map.get(metadata, :reason, :phoenix_exception)

    case reason do
      %{__struct__: Plug.Conn.WrapperError, kind: wrapped_kind, reason: wrapped_reason} ->
        {wrapped_kind, wrapped_reason}

      _reason ->
        {kind, reason}
    end
  end

  defp safe_abort(operation, kind, reason) do
    Reporter.aborted(operation, kind, reason)
  catch
    _kind, _reason -> :ok
  end

  defp handler_installed?(event), do: event |> :telemetry.list_handlers() |> Enum.any?(&(&1.id == @handler_id))

  defp call(request) do
    GenServer.call(__MODULE__, request)
  catch
    :exit, _reason -> :unavailable
  end
end
