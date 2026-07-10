defmodule NOne.Context.Process do
  @moduledoc false

  alias NOne.Context
  alias NOne.Operation

  @context_key {Context, :operations}

  def active_operations do
    Process.get(@context_key, [])
  end

  def with_operation(%Operation{} = operation, fun) when is_function(fun, 0) do
    with_operations([operation], fun)
  end

  def activate(%Operation{} = operation) do
    [operation | active_operations()]
    |> Enum.uniq_by(& &1.table)
    |> put_operations()

    :ok
  end

  def deactivate(%Operation{} = operation) do
    active_operations()
    |> Enum.reject(&(&1.table == operation.table))
    |> put_operations()

    :ok
  end

  def capture do
    %Context{operations: active_operations()}
  end

  def attach(operations, fun) when is_function(fun, 0) do
    with_operations(operations, fun)
  end

  defp with_operations(operations, fun) do
    previous = active_operations()

    operations
    |> Enum.concat(previous)
    |> Enum.uniq_by(& &1.table)
    |> put_operations()

    try do
      fun.()
    after
      put_operations(previous)
    end
  end

  defp put_operations([]) do
    Process.delete(@context_key)
  end

  defp put_operations(operations) do
    Process.put(@context_key, operations)
  end
end
