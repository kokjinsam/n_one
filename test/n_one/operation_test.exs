defmodule NOne.OperationTest do
  use ExUnit.Case, async: true

  alias NOne.Config
  alias NOne.Operation

  test "malformed operation policy becomes an observation error" do
    config = %{Config.new() | commands: :invalid}
    operation = Operation.open("reviews.index", config)

    assert :ok =
             Operation.record(operation, %{
               query: "SELECT * FROM users",
               params: [],
               source: "users"
             })

    assert :ok = Operation.record_observation_error(operation, {:throw, :secondary_failure})
    assert :ok = Operation.record_observation_error(operation, :opaque_failure)

    report = Operation.finish(operation)

    assert report.query_count == 1
    assert [_first_error, _second_error, _third_error] = report.observation_errors
    assert Enum.any?(report.observation_errors, &String.contains?(&1, "MapSet"))
    assert Enum.any?(report.observation_errors, &String.contains?(&1, "secondary_failure"))
    assert Enum.any?(report.observation_errors, &String.contains?(&1, "opaque_failure"))
  end

  test "closed operation storage fails closed" do
    operation = Operation.open("reviews.index", Config.new())
    assert :ok = Operation.close(operation)

    assert :closed = Operation.record(operation, %{query: "SELECT 1", params: [], source: nil})
    assert :closed = Operation.record_observation_error(operation, :late_error)
    assert :ok = Operation.close(operation)

    assert_raise NOne.ObservationError, ~r/storage closed/, fn ->
      Operation.finish(operation)
    end
  end

  test "only the owner process can finish an operation" do
    operation = Operation.open("reviews.index", Config.new())

    result =
      fn ->
        try do
          Operation.finish(operation)
        rescue
          error -> {:error, error}
        end
      end
      |> Task.async()
      |> Task.await()

    assert {:error, %ArgumentError{message: message}} = result
    assert message =~ "only the process that opened"

    assert %NOne.Report{} = Operation.finish(operation)
  end

  test "non-binary query metadata is normalized safely" do
    operation = Operation.open("reviews.index", Config.new())

    assert :ok = Operation.record(operation, %{query: :select_users, params: nil, source: nil})
    assert %NOne.Report{query_count: 1, observation_errors: []} = Operation.finish(operation)
  end
end
