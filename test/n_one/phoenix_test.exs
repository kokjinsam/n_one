defmodule NOne.PhoenixTest do
  use ExUnit.Case, async: false

  @query_event [:n_one_test, :repo, :query]
  @start_event [:phoenix, :router_dispatch, :start]
  @stop_event [:phoenix, :router_dispatch, :stop]
  @exception_event [:phoenix, :router_dispatch, :exception]

  setup do
    test_pid = self()
    handler_id = {__MODULE__, test_pid}

    :telemetry.attach(
      handler_id,
      [:n_one, :violation],
      &__MODULE__.handle_violation/4,
      test_pid
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  test "router dispatch lifecycle reports repeated queries and closes the operation" do
    metadata = %{conn: %{method: "GET"}, route: "/reviews/:id"}

    :telemetry.execute(@start_event, %{system_time: System.system_time()}, metadata)
    emit_query([1])
    emit_query([2])
    :telemetry.execute(@stop_event, %{duration: 1}, metadata)

    assert_receive {:n_one_violation, %{finding_count: 1, query_count: 2},
                    %{operation: "GET /reviews/:id", report: %NOne.Report{}}}

    emit_query([3])
    emit_query([4])
    refute_receive {:n_one_violation, _, _}
  end

  test "router dispatch exceptions close the operation" do
    metadata = %{conn: %{method: "POST"}, route: "/reviews"}

    :telemetry.execute(@start_event, %{system_time: System.system_time()}, metadata)
    emit_query([1])
    emit_query([2])

    :telemetry.execute(
      @exception_event,
      %{duration: 1},
      Map.merge(metadata, %{kind: :error, reason: :boom, stacktrace: []})
    )

    assert_receive {:n_one_violation, %{finding_count: 1}, %{operation: "POST /reviews"}}

    emit_query([3])
    emit_query([4])
    refute_receive {:n_one_violation, _, _}
  end

  test "router lifecycle tolerates unmatched stops and missing route metadata" do
    :telemetry.execute(@stop_event, %{duration: 1}, %{})

    :telemetry.execute(@start_event, %{system_time: System.system_time()}, %{})
    emit_query([1])
    emit_query([2])
    :telemetry.execute(@stop_event, %{duration: 1}, %{})

    assert_receive {:n_one_violation, %{finding_count: 1}, %{operation: "REQUEST unknown route"}}
  end

  test "router lifecycle fails closed when the instrumentation generation changes" do
    test_pid = self()
    handler_id = {__MODULE__, :observation_error, test_pid}

    :telemetry.attach(
      handler_id,
      [:n_one, :observation_error],
      &__MODULE__.handle_observation_error/4,
      test_pid
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    metadata = %{conn: %{method: "GET"}, route: "/reviews"}
    :telemetry.execute(@start_event, %{system_time: System.system_time()}, metadata)

    :sys.replace_state(NOne.Instrumentation, fn state ->
      %{state | observation_token: make_ref()}
    end)

    :telemetry.execute(@stop_event, %{duration: 1}, metadata)

    assert_receive {:observation_error, %{error_count: 1}, %{operation: "GET /reviews"}}
  end

  def handle_violation(_event, measurements, metadata, test_pid) do
    send(test_pid, {:n_one_violation, measurements, metadata})
  end

  def handle_observation_error(_event, measurements, metadata, test_pid) do
    send(test_pid, {:observation_error, measurements, metadata})
  end

  defp emit_query(params) do
    :telemetry.execute(
      @query_event,
      %{query_time: 1},
      %{
        query: "SELECT r0.* FROM reviews AS r0 WHERE r0.workspace_id = $1",
        params: params,
        source: "reviews"
      }
    )
  end
end
