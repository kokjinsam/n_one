defmodule EctoEcho.PhoenixIntegrationTest do
  use EctoEcho.Case, async: false

  import Phoenix.ConnTest

  alias Ecto.Adapters.SQL

  @endpoint EctoEcho.TestEndpoint
  @stop [:ecto_echo, :operation, :stop]

  setup_all do
    start_supervised!(EctoEcho.IntegrationRepo)
    start_supervised!(EctoEcho.TestEndpoint)
    :ok
  end

  setup do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, @stop, &__MODULE__.forward/4, self())
    on_exit(fn -> :telemetry.detach(id) end)
  end

  test "successful repeated-query response is preserved and uses the route pattern" do
    assert build_conn() |> get("/repeated") |> response(200) == "ok"
    assert_receive {:report, %{operation: "GET /repeated", findings: [_]}}
  end

  test "an explicit error response completes at before_send" do
    assert build_conn() |> get("/error") |> response(500) == "expected error"
    assert_receive {:report, %{operation: "GET /error", query_count: 1, findings: []}}
  end

  test "an exception rendered as an error response completes and later requests stay separate" do
    assert {500, _headers, "internal server error"} = assert_error_sent(500, fn -> get(build_conn(), "/exception") end)
    assert_receive {:report, %{operation: "GET /exception", query_count: 2, findings: [_]}}

    assert build_conn() |> get("/ok") |> response(200) == "ok"
    assert_receive {:report, %{operation: "GET /ok", query_count: 1, findings: []}}
  end

  test "sending a response inside observe preserves the observation" do
    conn =
      :get
      |> Plug.Test.conn("/observed")
      |> EctoEcho.Phoenix.call(EctoEcho.Phoenix.init([]))

    assert {:handler_result, %{state: :sent, status: 200, resp_body: "ok"}} =
             EctoEcho.observe(:handler, [], fn ->
               query!(1)
               conn = Plug.Conn.send_resp(conn, 200, "ok")
               query!(2)
               {:handler_result, conn}
             end)

    assert_receive {:report, %{operation: "GET route unavailable", query_count: 1}}
    assert_receive {:report, %{operation: :handler, query_count: 2}}
  end

  test "a caught Phoenix failure leaves no state above enclosing operations" do
    assert {:caught, %Plug.Conn{} = abandoned_conn} =
             EctoEcho.observe(:enclosing, [], fn ->
               result =
                 EctoEcho.observe(:outer, [], fn ->
                   conn = EctoEcho.Phoenix.call(Plug.Test.conn(:get, "/abandoned"), EctoEcho.Phoenix.init([]))

                   try do
                     raise "controller failed"
                   rescue
                     error in RuntimeError ->
                       assert Exception.message(error) == "controller failed"
                       {:caught, conn}
                   end
                 end)

               assert_receive {:report, %{operation: :outer, query_count: 0}}
               assert :later_result = EctoEcho.observe(:later, [], fn -> query!(1) end)
               assert_receive {:report, %{operation: :later, query_count: 1}}

               assert %{state: :sent} = Plug.Conn.send_resp(elem(result, 1), 200, "late")
               refute_receive {:report, %{operation: "GET route unavailable"}}

               result
             end)

    assert abandoned_conn.state == :unset
    assert_receive {:report, %{operation: :enclosing, query_count: 1}}
  end

  test "a propagated Phoenix failure leaves no state above enclosing operations" do
    assert :application_failed =
             EctoEcho.observe(:enclosing, [], fn ->
               assert catch_throw(
                        EctoEcho.observe(:outer, [], fn ->
                          conn =
                            EctoEcho.Phoenix.call(
                              Plug.Test.conn(:get, "/abandoned"),
                              EctoEcho.Phoenix.init([])
                            )

                          send(self(), {:abandoned_conn, conn})
                          throw(:application_failed)
                        end)
                      ) == :application_failed

               assert_receive {:abandoned_conn, abandoned_conn}
               assert :later_result = EctoEcho.observe(:later, [], fn -> query!(2) end)
               assert_receive {:report, %{operation: :later, query_count: 1}}

               assert %{state: :sent} = Plug.Conn.send_resp(abandoned_conn, 200, "late")
               refute_receive {:report, %{operation: "GET route unavailable"}}

               :application_failed
             end)

    assert_receive {:report, %{operation: :enclosing, query_count: 1}}
  end

  def forward(_event, _measurements, %{report: report}, pid), do: send(pid, {:report, report})

  defp query!(id) do
    SQL.query!(EctoEcho.IntegrationRepo, "SELECT ? AS id", [id])
    :later_result
  end
end
