defmodule NOne.InstrumentationTest do
  use ExUnit.Case, async: false

  @event [:n_one_test, :repo, :query]

  setup do
    on_exit(&ensure_application/0)
  end

  test "stopping the application detaches its query handler" do
    assert :ok = Application.stop(:n_one)

    refute NOne.Instrumentation.query_handler_installed?()
    assert [] = :telemetry.list_handlers(@event)
  end

  test "collect/3 fails closed when the installed query handler is missing" do
    assert :ok = :telemetry.detach(NOne.Instrumentation)

    assert_raise NOne.ObservationError, ~r/query instrumentation is unavailable/, fn ->
      NOne.collect("reviews.index", [], fn -> :ok end)
    end

    assert_raise NOne.ObservationError, ~r/query instrumentation is unavailable/, fn ->
      NOne.watch("reviews.index", [], fn -> :ok end)
    end

    restart_instrumentation()
    assert [%{id: NOne.Instrumentation}] = :telemetry.list_handlers(@event)
  end

  test "collect/3 fails closed when the query handler is lost during an operation" do
    assert_raise NOne.ObservationError, ~r/query instrumentation is unavailable/, fn ->
      NOne.collect("reviews.index", [], fn ->
        assert :ok = :telemetry.detach(NOne.Instrumentation)
      end)
    end
  end

  test "collect/3 fails closed when instrumentation restarts during an operation" do
    assert_raise NOne.ObservationError, ~r/query instrumentation is unavailable/, fn ->
      NOne.collect("reviews.index", [], fn -> restart_instrumentation() end)
    end
  end

  defp restart_instrumentation do
    old_pid = Process.whereis(NOne.Instrumentation)
    GenServer.stop(old_pid)
    await_restart(old_pid, 20)
  end

  defp ensure_instrumentation do
    case :telemetry.list_handlers(@event) do
      [%{id: NOne.Instrumentation}] -> :ok
      _handlers -> restart_instrumentation()
    end
  end

  defp ensure_application do
    {:ok, _applications} = Application.ensure_all_started(:n_one)
    ensure_instrumentation()
  end

  defp await_restart(_old_pid, 0), do: flunk("NOne instrumentation did not restart")

  defp await_restart(old_pid, attempts) do
    case Process.whereis(NOne.Instrumentation) do
      pid when is_pid(pid) and pid != old_pid ->
        if NOne.Instrumentation.query_handler_installed?() do
          :ok
        else
          Process.sleep(10)
          await_restart(old_pid, attempts - 1)
        end

      _pid ->
        Process.sleep(10)
        await_restart(old_pid, attempts - 1)
    end
  end
end
