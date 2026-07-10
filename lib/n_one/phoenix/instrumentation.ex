defmodule NOne.Phoenix.Instrumentation do
  @moduledoc false

  alias NOne.Config
  alias NOne.Operation

  @start_event [:phoenix, :router_dispatch, :start]
  @stop_event [:phoenix, :router_dispatch, :stop]
  @exception_event [:phoenix, :router_dispatch, :exception]
  @operation_key {NOne.Phoenix, :operations}

  def events, do: [@start_event, @stop_event, @exception_event]

  def handle_event(@start_event, metadata, %Config{} = config) do
    operation =
      metadata
      |> operation_name()
      |> Operation.open(config)

    observation_token = NOne.Instrumentation.observation_token()

    if observation_token == :error do
      Operation.record_observation_error(operation, "no NOne query handler is installed")
    end

    NOne.Context.Process.activate(operation)
    Process.put(@operation_key, [{operation, observation_token} | operations()])
    :ok
  end

  def handle_event(event, _metadata, %Config{}) when event in [@stop_event, @exception_event] do
    case pop_operation() do
      nil ->
        :ok

      {operation, observation_token} ->
        NOne.Context.Process.deactivate(operation)

        try do
          if NOne.Instrumentation.observation_lost?(observation_token) do
            Operation.record_observation_error(operation, "NOne query handler was lost during the operation")
          end

          operation
          |> Operation.finish()
          |> NOne.enforce!(operation.config)
        after
          Operation.close(operation)
        end
    end
  end

  def handle_event(_event, _metadata, _config), do: :ok

  defp operation_name(metadata) do
    method =
      case Map.get(metadata, :conn) do
        %{method: method} when is_binary(method) -> method
        _conn -> "REQUEST"
      end

    route = Map.get(metadata, :route, "unknown route")
    "#{method} #{route}"
  end

  defp pop_operation do
    case operations() do
      [{operation, observation_token} | rest] ->
        put_operations(rest)
        {operation, observation_token}

      [] ->
        nil
    end
  end

  defp operations do
    Process.get(@operation_key, [])
  end

  defp put_operations([]) do
    Process.delete(@operation_key)
  end

  defp put_operations(operations) do
    Process.put(@operation_key, operations)
  end
end
