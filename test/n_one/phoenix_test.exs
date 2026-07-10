defmodule NOne.PhoenixTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Plug.Conn
  import Plug.Test

  @query_event [:n_one_test, :repo, :query]
  @exception_event [:phoenix, :router_dispatch, :exception]

  setup do
    env =
      Map.new([:enabled, :on_violation, :max_occurrences], fn key ->
        {key, Application.fetch_env(:n_one, key)}
      end)

    test_pid = self()
    handler_id = {__MODULE__, test_pid}

    :telemetry.attach(
      handler_id,
      [:n_one, :violation],
      &__MODULE__.handle_violation/4,
      test_pid
    )

    on_exit(fn ->
      :telemetry.detach(handler_id)
      Enum.each(env, &restore_env/1)
    end)
  end

  test "repeated queries raise before the response is sent" do
    conn =
      :get
      |> conn("/reviews")
      |> NOne.Phoenix.call(NOne.Phoenix.init(max_occurrences: 1))

    emit_query([1])
    emit_query([2])

    assert_raise NOne.Violation, fn -> send_resp(conn, 200, "ok") end
    assert_raise RuntimeError, ~r/no sent response available/, fn -> sent_resp(conn) end
  end

  test "a normal response passes through unchanged" do
    conn =
      :get
      |> conn("/reviews")
      |> NOne.Phoenix.call(NOne.Phoenix.init(on_violation: :raise, max_occurrences: 1))

    emit_query([1])

    response_conn = send_resp(conn, 201, "created")

    assert response_conn.status == 201
    assert response_conn.resp_body == "created"
    assert {201, _headers, "created"} = sent_resp(response_conn)
  end

  test "a router exception cancels the operation without masking the original error" do
    conn =
      :get
      |> conn("/reviews")
      |> NOne.Phoenix.call(NOne.Phoenix.init(on_violation: :raise, max_occurrences: 1))

    assert_raise RuntimeError, "controller failed", fn ->
      try do
        emit_query([1])
        emit_query([2])
        raise "controller failed"
      rescue
        error ->
          emit_router_exception(conn, error, __STACKTRACE__)
          reraise error, __STACKTRACE__
      end
    end

    error_conn = send_resp(conn, 500, "internal server error")
    assert {500, _headers, "internal server error"} = sent_resp(error_conn)
  end

  test "error rendering does not enforce a finished operation twice" do
    conn =
      :get
      |> conn("/reviews")
      |> NOne.Phoenix.call(NOne.Phoenix.init(on_violation: :raise, max_occurrences: 1))

    emit_query([1])
    emit_query([2])

    violation = assert_raise NOne.Violation, fn -> send_resp(conn, 200, "ok") end
    emit_router_exception(conn, violation, [])

    error_conn = send_resp(conn, 500, "internal server error")
    assert {500, _headers, "internal server error"} = sent_resp(error_conn)
  end

  test "disabled mode is inert" do
    Application.put_env(:n_one, :enabled, false)

    conn =
      :get
      |> conn("/reviews")
      |> NOne.Phoenix.call(NOne.Phoenix.init(max_occurrences: 0, legacy_option: true))

    emit_query([1])
    emit_query([2])

    response_conn = send_resp(conn, 200, "ok")
    assert {200, _headers, "ok"} = sent_resp(response_conn)
  end

  test "off mode is inert" do
    Application.put_env(:n_one, :on_violation, :off)

    conn =
      :get
      |> conn("/reviews")
      |> NOne.Phoenix.call(NOne.Phoenix.init([]))

    emit_query([1])
    emit_query([2])

    response_conn = send_resp(conn, 200, "ok")
    assert {200, _headers, "ok"} = sent_resp(response_conn)
  end

  test "log mode reports and sends the response" do
    Application.put_env(:n_one, :on_violation, :log)
    Application.put_env(:n_one, :max_occurrences, 1)

    log =
      capture_log(fn ->
        conn =
          :get
          |> conn("/reviews")
          |> NOne.Phoenix.call(NOne.Phoenix.init([]))

        emit_query([1])
        emit_query([2])

        response_conn = send_resp(conn, 200, "ok")
        assert {200, _headers, "ok"} = sent_resp(response_conn)
      end)

    assert log =~ "NOne detected 1 repeated query finding"
  end

  test "telemetry mode reports and sends the response" do
    Application.put_env(:n_one, :on_violation, :telemetry)
    Application.put_env(:n_one, :max_occurrences, 1)

    conn =
      :get
      |> conn("/reviews")
      |> NOne.Phoenix.call(NOne.Phoenix.init([]))

    emit_query([1])
    emit_query([2])

    response_conn = send_resp(conn, 200, "ok")

    assert_receive {:n_one_violation, %{finding_count: 1, query_count: 2}, %{operation: "GET /reviews"}}

    assert {200, _headers, "ok"} = sent_resp(response_conn)
  end

  test "nested manual boundaries observe the same request queries" do
    Application.put_env(:n_one, :on_violation, :telemetry)
    Application.put_env(:n_one, :max_occurrences, 1)

    conn =
      :get
      |> conn("/reviews")
      |> NOne.Phoenix.call(NOne.Phoenix.init([]))

    response_conn =
      NOne.watch("reviews.load", [], fn ->
        emit_query([1])
        emit_query([2])
        send_resp(conn, 200, "ok")
      end)

    assert_receive {:n_one_violation, %{finding_count: 1, query_count: 2}, %{operation: "GET /reviews"}}

    assert_receive {:n_one_violation, %{finding_count: 1, query_count: 2}, %{operation: "reviews.load"}}

    assert {200, _headers, "ok"} = sent_resp(response_conn)
  end

  test "concurrent requests remain isolated" do
    Application.put_env(:n_one, :on_violation, :raise)
    Application.put_env(:n_one, :max_occurrences, 1)
    parent = self()

    tasks =
      Enum.map(1..10, fn id ->
        Task.async(fn ->
          conn =
            :get
            |> conn("/reviews/#{id}")
            |> NOne.Phoenix.call(NOne.Phoenix.init([]))

          send(parent, {:ready, self()})

          receive do
            :emit -> emit_query([id])
          end

          response_conn = send_resp(conn, 200, "ok")
          sent_resp(response_conn)
        end)
      end)

    Enum.each(tasks, fn _task -> assert_receive {:ready, _pid} end)
    Enum.each(tasks, &send(&1.pid, :emit))

    responses = Enum.map(tasks, &Task.await/1)
    assert Enum.all?(responses, &match?({200, _headers, "ok"}, &1))
  end

  test "child-process queries remain outside the request boundary" do
    Application.put_env(:n_one, :on_violation, :raise)
    Application.put_env(:n_one, :max_occurrences, 1)

    conn =
      :get
      |> conn("/reviews")
      |> NOne.Phoenix.call(NOne.Phoenix.init([]))

    fn ->
      emit_query([1])
      emit_query([2])
    end
    |> Task.async()
    |> Task.await()

    response_conn = send_resp(conn, 200, "ok")
    assert {200, _headers, "ok"} = sent_resp(response_conn)
  end

  def handle_violation(_event, measurements, metadata, test_pid) do
    send(test_pid, {:n_one_violation, measurements, metadata})
  end

  defp restore_env({key, {:ok, value}}), do: Application.put_env(:n_one, key, value)
  defp restore_env({key, :error}), do: Application.delete_env(:n_one, key)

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

  defp emit_router_exception(conn, reason, stacktrace) do
    :telemetry.execute(
      @exception_event,
      %{duration: 1},
      %{conn: conn, kind: :error, reason: reason, stacktrace: stacktrace}
    )
  end
end
