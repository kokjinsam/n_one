defmodule EctoEcho.PhoenixIntegrationTest do
  use EctoEcho.Case, async: false

  import Phoenix.ConnTest

  @endpoint EctoEcho.TestEndpoint
  @stop [:ecto_echo, :operation, :stop]
  @failure [:ecto_echo, :diagnostic, :failure]
  @aborted [:ecto_echo, :operation, :aborted]

  defmodule RaisingSuppressor do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(_finding), do: raise("suppressor unavailable")
  end

  defmodule ThrowingSuppressor do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(_finding), do: throw(:suppressor_unavailable)
  end

  defmodule ExitingSuppressor do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(_finding), do: exit(:suppressor_unavailable)
  end

  setup_all do
    start_supervised!(EctoEcho.IntegrationRepo)
    start_supervised!(EctoEcho.TestEndpoint)
    :ok
  end

  setup do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach_many(id, [@stop, @failure, @aborted], &__MODULE__.forward/4, self())

    on_exit(fn ->
      :telemetry.detach(id)
      ensure_instrumentation()
    end)
  end

  test "successful repeated-query response is preserved and uses the route pattern" do
    assert build_conn() |> get("/repeated") |> response(200) == "ok"
    assert_receive {:report, %{operation: "GET /repeated", findings: [_]}}
  end

  test "successful zero-finding response publishes a completed operation" do
    assert build_conn() |> get("/ok") |> response(200) == "ok"
    assert_receive {:report, %{operation: "GET /ok", findings: []}}
  end

  test "controller exception remains the original exception" do
    assert {500, _headers, "internal server error"} = assert_error_sent(500, fn -> get(build_conn(), "/exception") end)

    assert_receive {:aborted,
                    %{operation: "GET /exception", kind: :error, reason: %RuntimeError{message: "controller failed"}}}

    refute_receive {:report, %{operation: "GET /exception"}}
  end

  test "missing instrumentation does not change a successful response" do
    :ok = :telemetry.detach(EctoEcho.Instrumentation)
    assert build_conn() |> get("/ok") |> response(200) == "ok"
    assert_receive {:failure, %{operation: "GET /ok", reason: :instrumentation_unavailable_at_start}}
  end

  test "suppression errors, throws, and exits preserve a successful response" do
    Enum.each([RaisingSuppressor, ThrowingSuppressor, ExitingSuppressor], &assert_suppression_failure/1)
  end

  def forward(@failure, _measurements, metadata, pid), do: send(pid, {:failure, metadata})
  def forward(@aborted, _measurements, metadata, pid), do: send(pid, {:aborted, metadata})
  def forward(_event, _measurements, %{report: report}, pid), do: send(pid, {:report, report})

  defp assert_suppression_failure(suppressor) do
    conn = Plug.Test.conn(:get, "/diagnostic")
    observed_conn = EctoEcho.Phoenix.call(conn, EctoEcho.Phoenix.init(max_occurrences: 1, suppressor: suppressor))
    emit([1])
    emit([2])

    assert %{state: :sent, status: 200, resp_body: "ok"} = Plug.Conn.send_resp(observed_conn, 200, "ok")
    assert_receive {:failure, %{operation: "GET route unavailable", reason: {:suppression_failed, _message}}}
    assert_receive {:report, %{operation: "GET route unavailable", findings: [_]}}
    refute_receive {:aborted, %{operation: "GET route unavailable"}}
  end

  defp emit(params) do
    :telemetry.execute([:ecto_echo_test, :repo, :query], %{}, %{
      repo: EctoEcho.IntegrationRepo,
      source: "posts",
      query: "SELECT * FROM posts WHERE id = $1",
      params: params
    })
  end

  defp ensure_instrumentation do
    if !EctoEcho.Instrumentation.query_handler_installed?() do
      old = Process.whereis(EctoEcho.Instrumentation)
      GenServer.stop(old)
      await_restart(old, 50)
    end
  end

  defp await_restart(_old, 0), do: flunk("instrumentation did not restart")

  defp await_restart(old, attempts) do
    case Process.whereis(EctoEcho.Instrumentation) do
      pid when is_pid(pid) and pid != old ->
        if EctoEcho.Instrumentation.query_handler_installed?(), do: :ok, else: retry(old, attempts)

      _pid ->
        retry(old, attempts)
    end
  end

  defp retry(old, attempts),
    do:
      (
        Process.sleep(10)
        await_restart(old, attempts - 1)
      )
end
