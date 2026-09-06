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
  end

  test "raise enforcement uses ObservationError for an indeterminate group" do
    assert_raise NOne.ObservationError, ~r/could not determine/, fn ->
      NOne.watch(
        "reviews.index",
        [max_occurrences: 1, min_parameter_variants: 2],
        fn ->
          emit_query([1])
          emit_query(nil)
        end
      )
    end
  end

  test "log enforcement distinguishes an observation error from a finding" do
    log =
      capture_log(fn ->
        NOne.watch(
          "reviews.index",
          [max_occurrences: 1, min_parameter_variants: 2, on_violation: :log],
          fn ->
            emit_query([1])
            emit_query(nil)
          end
        )
      end)

    assert log =~ "could not determine"
    refute log =~ "detected 1 repeated query finding"
  end

  test "telemetry enforcement emits a distinct observation-error event" do
    test_pid = self()
    handler_id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler_id,
        [:n_one, :observation_error],
        fn _event, measurements, metadata, pid ->
          send(pid, {:observation_error, measurements, metadata})
        end,
        test_pid
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    assert :ok =
             NOne.watch(
               "reviews.index",
               [max_occurrences: 1, min_parameter_variants: 2, on_violation: :telemetry],
               fn ->
                 emit_query([1])
                 emit_query(nil)
               end
             )

    assert_receive {:observation_error, %{group_count: 1, query_count: 2}, %{operation: "reviews.index"}}
  end

  test "log enforcement reports confirmed and indeterminate groups together" do
    log =
      capture_log(fn ->
        mixed_watch(:log)
      end)

    assert log =~ "NOne detected 1 repeated query finding"
    assert log =~ "NOne could not determine whether 1 repeated query group"
    assert log =~ "NOne confirmed repeated-query findings:"
    assert log =~ "NOne indeterminate repeated-query groups:"
  end

  test "telemetry enforcement emits confirmed and indeterminate events together" do
    test_pid = self()
    handler_id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach_many(
        handler_id,
        [[:n_one, :violation], [:n_one, :observation_error]],
        fn event, measurements, metadata, pid ->
          send(pid, {event, measurements, metadata})
        end,
        test_pid
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    assert :ok = mixed_watch(:telemetry)

    assert_receive {[:n_one, :violation], %{finding_count: 1, query_count: 4}, metadata}
    assert %{operation: "mixed", report: %{findings: [_finding]}} = metadata

    assert_receive {[:n_one, :observation_error], %{group_count: 1, query_count: 4}, metadata}
    assert %{operation: "mixed", report: %{indeterminate: [_finding]}} = metadata

    refute_receive {[:n_one, :violation], _measurements, _metadata}
    refute_receive {[:n_one, :observation_error], _measurements, _metadata}
  end

  test "raise enforcement gives ObservationError precedence for mixed results" do
    assert_raise NOne.ObservationError, fn -> mixed_watch(:raise) end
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
               :result
             end)
  end

  defp mixed_watch(action) do
    NOne.watch(
      "mixed",
      [max_occurrences: 1, min_parameter_variants: 2, on_violation: action],
      fn ->
        emit_query("SELECT confirmed WHERE id = $1", [1], "confirmed")
        emit_query("SELECT confirmed WHERE id = $1", [2], "confirmed")
        emit_query("SELECT indeterminate WHERE id = $1", [1], "indeterminate")
        emit_query("SELECT indeterminate WHERE id = $1", nil, "indeterminate")
      end
    )
  end

  defp emit_query(params), do: emit_query("SELECT r0.* FROM reviews AS r0 WHERE r0.workspace_id = $1", params, "reviews")

  defp emit_query(query, params, source) do
    :telemetry.execute(
      @event,
      %{query_time: 1},
      %{
        query: query,
        params: params,
        source: source
      }
    )
  end
end
