defmodule EctoEcho.AutomaticTest do
  use EctoEcho.Case, async: false

  import ExUnit.CaptureLog

  @query_event [:ecto_echo_test, :repo, :query]
  @stop_event [:ecto_echo, :operation, :stop]

  defmodule SuppressAll do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(_finding), do: {:suppress, "Expected repetition in this test."}
  end

  defmodule BrokenSuppressor do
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

  defmodule InvalidSuppressor do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(_finding), do: :invalid
  end

  defmodule BlankSuppressor do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(_finding), do: {:suppress, "  "}
  end

  test "observe executes once, preserves results, and publishes completed operations" do
    handler = attach()
    Process.put(:runs, 0)

    assert :result =
             EctoEcho.observe(:clean, [max_occurrences: 1], fn ->
               Process.put(:runs, Process.get(:runs) + 1)
               :result
             end)

    assert Process.get(:runs) == 1
    assert_receive {@stop_event, %{query_count: 0, finding_count: 0}, %{report: %{operation: :clean}}}
    :telemetry.detach(handler)
  end

  test "invalid operation names and options disable observation and still execute once" do
    handler = attach()

    assert_disabled({:invalid, 1}, [])
    assert_disabled(:valid, unknown: true)
    assert_disabled(:valid, max_occurrences: 0)

    refute_receive {@stop_event, _, _}
    :telemetry.detach(handler)
  end

  test "observe preserves the original raise, throw, and exit" do
    assert_raise RuntimeError, "application failed", fn ->
      EctoEcho.observe(:raise, [], fn -> raise "application failed" end)
    end

    assert catch_throw(EctoEcho.observe(:throw, [], fn -> throw(:application_failed) end)) == :application_failed
    assert catch_exit(EctoEcho.observe(:exit, [], fn -> exit(:application_failed) end)) == :application_failed
  end

  test "missing instrumentation does not change application behavior" do
    :ok = :telemetry.detach(EctoEcho.Instrumentation)
    on_exit(&restart_instrumentation/0)
    handler = attach()
    assert :worked = EctoEcho.observe(:observe, [], fn -> :worked end)
    assert_receive {@stop_event, %{query_count: 0}, %{report: %{operation: :observe}}}
    :telemetry.detach(handler)
  end

  test "valid suppression moves findings and broken suppression leaves them active" do
    original = EctoEcho.Config.snapshot()
    handler = attach()

    :persistent_term.put({EctoEcho.Config, :snapshot}, %{original | suppressor: SuppressAll})

    EctoEcho.observe(:suppressed, [max_occurrences: 1], fn ->
      emit([1])
      emit([2])
    end)

    assert_receive {@stop_event, %{finding_count: 0, suppressed_finding_count: 1},
                    %{report: %{suppressed_findings: [%{suppression_reason: "Expected repetition in this test."}]}}}

    assert_broken_suppressor(original, BrokenSuppressor)
    assert_broken_suppressor(original, ThrowingSuppressor)
    assert_broken_suppressor(original, ExitingSuppressor)
    assert_broken_suppressor(original, InvalidSuppressor)
    assert_broken_suppressor(original, BlankSuppressor)

    :persistent_term.put({EctoEcho.Config, :snapshot}, original)
    :telemetry.detach(handler)
  end

  test "Logger writes one warning for active findings and none for suppressed-only reports" do
    original = EctoEcho.Config.snapshot()
    on_exit(fn -> :persistent_term.put({EctoEcho.Config, :snapshot}, original) end)
    :persistent_term.put({EctoEcho.Config, :snapshot}, %{original | logger: true, suppressor: nil})

    log =
      capture_log(fn ->
        EctoEcho.observe(:logger, [max_occurrences: 1], fn ->
          emit([1])
          emit([2])
        end)
      end)

    assert [_before, _after] = String.split(log, "EctoEcho found 1 repeated-query finding(s)")

    :persistent_term.put({EctoEcho.Config, :snapshot}, %{original | logger: true, suppressor: SuppressAll})

    assert capture_log(fn ->
             EctoEcho.observe(:logger, [max_occurrences: 1], fn ->
               emit([1])
               emit([2])
             end)
           end) == ""
  end

  def forward(event, measurements, metadata, pid), do: send(pid, {event, measurements, metadata})

  defp attach do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, @stop_event, &__MODULE__.forward/4, self())
    id
  end

  defp emit(params),
    do:
      :telemetry.execute(@query_event, %{}, %{
        repo: EctoEcho.IntegrationRepo,
        source: "posts",
        query: "SELECT * FROM posts WHERE id = $1",
        params: params
      })

  defp assert_disabled(name, options) do
    Process.put(:runs, 0)

    assert :result =
             EctoEcho.observe(name, options, fn ->
               Process.put(:runs, Process.get(:runs) + 1)
               emit([1])
               :result
             end)

    assert Process.get(:runs) == 1
  end

  defp assert_broken_suppressor(original, suppressor) do
    :persistent_term.put({EctoEcho.Config, :snapshot}, %{original | suppressor: suppressor})

    EctoEcho.observe(:broken, [max_occurrences: 1], fn ->
      emit([1])
      emit([2])
    end)

    assert_receive {@stop_event, %{finding_count: 1, suppressed_finding_count: 0}, %{report: %{findings: [_]}}}
  end

  defp restart_instrumentation do
    old = Process.whereis(EctoEcho.Instrumentation)
    if is_pid(old), do: GenServer.stop(old)
  end
end
