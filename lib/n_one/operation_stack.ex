defmodule NOne.OperationStack do
  @moduledoc false

  alias NOne.Config
  alias NOne.Operation

  @operations_key {__MODULE__, :operations}

  def open(name, %Config{} = config, kind \\ :manual) do
    operation = Operation.new(name, config, kind)
    put_operations([operation | operations()])
    operation.id
  end

  def record(metadata) when is_map(metadata) do
    case operations() do
      [] -> :ok
      operations -> operations |> Enum.map(&Operation.record(&1, metadata)) |> put_operations()
    end
  end

  def finish(operation_id) when is_reference(operation_id) do
    case operations() do
      [%Operation{id: ^operation_id} = operation | rest] ->
        put_operations(rest)
        Operation.report(operation)

      operations ->
        if Enum.any?(operations, &(&1.id == operation_id)) do
          raise ArgumentError, "NOne operation boundaries must finish in last-in, first-out order"
        else
          raise ArgumentError, "NOne operation is no longer open"
        end
    end
  end

  def finish_if_open(operation_id) when is_reference(operation_id) do
    operations = operations()

    case Enum.find(operations, &(&1.id == operation_id)) do
      %Operation{} = operation ->
        operations
        |> Enum.reject(&(&1.id == operation_id))
        |> put_operations()

        {:ok, Operation.report(operation)}

      nil ->
        :closed
    end
  end

  def close(operation_id) when is_reference(operation_id) do
    operations()
    |> Enum.reject(&(&1.id == operation_id))
    |> put_operations()
  end

  def close_latest(kind) when kind in [:manual, :phoenix] do
    case Enum.find(operations(), &(&1.kind == kind)) do
      %Operation{id: operation_id} -> close(operation_id)
      nil -> :ok
    end
  end

  defp operations do
    Process.get(@operations_key, [])
  end

  defp put_operations([]) do
    Process.delete(@operations_key)
    :ok
  end

  defp put_operations(operations) do
    Process.put(@operations_key, operations)
    :ok
  end
end
