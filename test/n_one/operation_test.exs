defmodule NOne.OperationTest do
  use ExUnit.Case, async: true

  alias NOne.Config
  alias NOne.Operation

  test "manual operations finish in last-in, first-out order" do
    outer = Operation.open(:outer, Config.new())
    inner = Operation.open(:inner, Config.new())

    assert_raise ArgumentError, ~r/last-in, first-out/, fn -> Operation.finish(outer) end
    assert %NOne.Report{operation: :inner} = Operation.finish(inner)
    assert %NOne.Report{operation: :outer} = Operation.finish(outer)
  end

  test "Phoenix completion remains idempotent" do
    operation = Operation.open(:request, Config.new(), :phoenix)

    assert {:ok, %NOne.Report{operation: :request}} = Operation.finish_if_open(operation)
    assert :closed = Operation.finish_if_open(operation)
  end
end
