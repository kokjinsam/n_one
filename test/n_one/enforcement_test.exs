defmodule NOne.EnforcementTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  @event [:n_one_test, :repo, :query]

  test "log enforcement reports repeated queries" do
    log =
      capture_log(fn ->
        NOne.watch("reviews.index", [max_occurrences: 1, on_violation: :log], fn ->
          emit_query([1])
          emit_query([2])
        end)
      end)

    assert log =~ "NOne detected 1 repeated query finding"
    assert log =~ "2 occurrence(s), 1 repeat(s)"
  end

  test "off enforcement returns the wrapped result without creating an operation" do
    assert :result =
             NOne.watch("reviews.index", [on_violation: :off], fn ->
               emit_query([1])
               :result
             end)

    assert %NOne.Context{operations: []} = NOne.capture_context()
  end

  test "disabled instrumentation makes watch/3 an inert boundary" do
    enabled = Application.fetch_env(:n_one, :enabled)

    on_exit(fn ->
      case enabled do
        {:ok, value} -> Application.put_env(:n_one, :enabled, value)
        :error -> Application.delete_env(:n_one, :enabled)
      end
    end)

    Application.put_env(:n_one, :enabled, false)

    assert :result =
             NOne.watch("reviews.index", [max_occurrences: 0, legacy_option: true], fn ->
               assert %NOne.Context{operations: []} = NOne.capture_context()
               :result
             end)
  end

  test "observation errors can be logged or emitted as telemetry" do
    report = %NOne.Report{
      operation: "reviews.index",
      observation_errors: ["handler failed"]
    }

    assert capture_log(fn -> NOne.enforce!(report, on_violation: :log) end) =~
             "NOne observation failed"

    test_pid = self()
    handler_id = {__MODULE__, test_pid}

    :telemetry.attach(
      handler_id,
      [:n_one, :observation_error],
      &__MODULE__.handle_observation_error/4,
      test_pid
    )

    try do
      assert :ok = NOne.enforce!(report, on_violation: :telemetry)
      assert_receive {:observation_error, %{error_count: 1}, %{operation: "reviews.index"}}
      assert :ok = NOne.enforce!(report, on_violation: :off)
    after
      :telemetry.detach(handler_id)
    end
  end

  def handle_observation_error(_event, measurements, metadata, test_pid) do
    send(test_pid, {:observation_error, measurements, metadata})
  end

  defp emit_query(params) do
    :telemetry.execute(
      @event,
      %{query_time: 1},
      %{
        query: "SELECT r0.* FROM reviews AS r0 WHERE r0.workspace_id = $1",
        params: params,
        source: "reviews"
      }
    )
  end
end
