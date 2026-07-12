defmodule NOne.PhoenixIntegrationTest do
  use ExUnit.Case, async: false

  import Phoenix.ConnTest

  @endpoint NOne.TestEndpoint
  @exception_event [:phoenix, :router_dispatch, :exception]

  setup_all do
    start_supervised!(NOne.IntegrationRepo)
    start_supervised!(NOne.TestEndpoint)

    :ok
  end

  setup do
    test_pid = self()
    handler_id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler_id,
        @exception_event,
        &__MODULE__.handle_router_exception/4,
        test_pid
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  test "a real Phoenix controller response completes normally" do
    conn = get(build_conn(), "/ok")

    assert response(conn, 200) == "ok"
  end

  test "repeated queries replace a successful controller response with an error response" do
    assert {500, _headers, "internal server error"} =
             assert_error_sent(500, fn -> get(build_conn(), "/repeated") end)

    assert_receive {:router_exception, %NOne.Violation{}}
  end

  test "a controller exception renders without being replaced by an NOne violation" do
    assert {500, _headers, "internal server error"} =
             assert_error_sent(500, fn -> get(build_conn(), "/exception") end)

    assert_receive {:router_exception, %RuntimeError{message: "controller failed"}}
  end

  def handle_router_exception(_event, _measurements, metadata, test_pid) do
    reason =
      case metadata.reason do
        %Plug.Conn.WrapperError{reason: reason} -> reason
        reason -> reason
      end

    send(test_pid, {:router_exception, reason})
  end
end
