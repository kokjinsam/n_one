defmodule EctoEcho.AutomaticTest do
  use EctoEcho.Case, async: false

  import ExUnit.CaptureLog

  @query_event [:ecto_echo_test, :repo, :query]
  @stop_event [:ecto_echo, :operation, :stop]
  @aborted_event [:ecto_echo, :operation, :aborted]
  @failure_event [:ecto_echo, :diagnostic, :failure]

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

  defmodule BlankReasonSuppressor do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(_finding), do: {:suppress, "  "}
  end

  defmodule MixedSuppressor do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(%{source: "active"}), do: :keep
    def suppress(%{source: "suppressed"}), do: {:suppress, "Expected fixture query."}
    def suppress(%{source: "failed"}), do: raise("suppressor unavailable")
  end

  defmodule SuppressAll do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(_finding), do: {:suppress, "Expected repetition in this test."}
  end

  setup do
    handler = {__MODULE__, make_ref()}
    :ok = :telemetry.attach_many(handler, [@stop_event, @aborted_event, @failure_event], &__MODULE__.forward/4, self())

    on_exit(fn ->
      :telemetry.detach(handler)
      ensure_instrumentation()
    end)

    :ok
  end

  test "observe executes once, returns its result, and publishes zero or active findings" do
    assert :result =
             EctoEcho.observe(:clean, [max_occurrences: 1], fn ->
               emit([1])
               :result
             end)

    assert_receive {@stop_event, %{query_count: 1, finding_count: 0}, %{report: %{operation: :clean}}}

    Process.put(:runs, 0)

    assert :result =
             EctoEcho.observe(:repeated, [max_occurrences: 1], fn ->
               Process.put(:runs, Process.get(:runs) + 1)
               emit([1])
               emit([2])
               :result
             end)

    assert Process.get(:runs) == 1
    assert_receive {@stop_event, %{query_count: 2, finding_count: 1}, %{report: %{operation: :repeated}}}
  end

  test "observe preserves original raise, throw, and exit" do
    assert_raise RuntimeError, "application failed", fn ->
      EctoEcho.observe(:raise, [], fn -> raise "application failed" end)
    end

    assert catch_throw(EctoEcho.observe(:throw, [], fn -> throw(:application_failed) end)) == :application_failed
    assert catch_exit(EctoEcho.observe(:exit, [], fn -> exit(:application_failed) end)) == :application_failed
    assert_receive {@aborted_event, _, %{operation: :raise, reason: %RuntimeError{}}}
    assert_receive {@aborted_event, _, %{operation: :throw, reason: :application_failed}}
    assert_receive {@aborted_event, _, %{operation: :exit, reason: :application_failed}}
  end

  test "collect fails closed and observe stays non-fatal when instrumentation is absent" do
    :ok = :telemetry.detach(EctoEcho.Instrumentation)
    assert_raise EctoEcho.ObservationError, fn -> EctoEcho.collect(:collect, [], fn -> :never end) end
    assert :worked = EctoEcho.observe(:observe, [], fn -> :worked end)
    assert_receive {@failure_event, %{count: 1}, %{operation: :observe, reason: :instrumentation_unavailable_at_start}}
  end

  test "instrumentation restart invalidates collect and reports observe failure" do
    assert_raise EctoEcho.ObservationError, fn ->
      EctoEcho.collect(:collect, [], fn -> restart_instrumentation() end)
    end

    assert :worked =
             EctoEcho.observe(:observe, [], fn ->
               restart_instrumentation()
               :worked
             end)

    assert_receive {@failure_event, _, %{operation: :observe, reason: :instrumentation_changed}}
  end

  test "automatic suppression failure is diagnostic and does not replace the result" do
    suppressors = [BrokenSuppressor, ThrowingSuppressor, ExitingSuppressor, InvalidSuppressor, BlankReasonSuppressor]
    Enum.each(suppressors, &assert_automatic_suppression_failure/1)
  end

  test "a failed suppression does not discard active findings or valid suppressions" do
    assert :worked =
             EctoEcho.observe(:mixed, [max_occurrences: 1, suppressor: MixedSuppressor], fn ->
               emit([1], source: "active")
               emit([2], source: "active")
               emit([1], source: "suppressed")
               emit([2], source: "suppressed")
               emit([1], source: "failed")
               emit([2], source: "failed")
               :worked
             end)

    assert_receive {@failure_event, _, %{operation: :mixed, reason: {:suppression_failed, _message}}}

    assert_receive {@stop_event, %{query_count: 6, finding_count: 2, suppressed_finding_count: 1}, %{report: report}}

    assert Enum.map(report.findings, & &1.source) == ["active", "failed"]
    assert [%{source: "suppressed", suppression_reason: "Expected fixture query."}] = report.suppressed_findings
  end

  test "collect raises for all suppression failures and does not publish" do
    suppressors = [BrokenSuppressor, ThrowingSuppressor, ExitingSuppressor, InvalidSuppressor, BlankReasonSuppressor]
    Enum.each(suppressors, &assert_collect_suppression_failure/1)
  end

  test "missing instrumentation reports failure and application abort independently" do
    :ok = :telemetry.detach(EctoEcho.Instrumentation)

    failures = [
      {:raise, :error, fn -> raise "application failed" end},
      {:throw, :throw, fn -> throw(:application_failed) end},
      {:exit, :exit, fn -> exit(:application_failed) end}
    ]

    Enum.each(failures, &assert_missing_instrumentation_failure/1)
  end

  test "Logger writes one actionable warning for active findings and none for suppressed findings" do
    previous = Application.get_env(:ecto_echo, :logger)
    on_exit(fn -> Application.put_env(:ecto_echo, :logger, previous) end)
    Application.put_env(:ecto_echo, :logger, true)

    log =
      capture_log(fn ->
        EctoEcho.observe(:logger, [max_occurrences: 1], fn ->
          emit([1])
          emit([2])
        end)
      end)

    assert [_prefix, _suffix] = String.split(log, "EctoEcho found 1 repeated-query finding(s)")
    assert log =~ "Occurrences: 2"
    assert log =~ "EE-"

    suppressed =
      capture_log(fn ->
        EctoEcho.observe(:logger, [max_occurrences: 1, suppressor: SuppressAll], fn ->
          emit([1])
          emit([2])
        end)
      end)

    assert suppressed == ""
  end

  def forward(event, measurements, metadata, pid), do: send(pid, {event, measurements, metadata})

  defp assert_automatic_suppression_failure(suppressor) do
    assert :worked =
             EctoEcho.observe(:suppression, [max_occurrences: 1, suppressor: suppressor], fn ->
               emit([1])
               emit([2])
               :worked
             end)

    assert_receive {@failure_event, _, %{operation: :suppression, reason: {:suppression_failed, message}}}
    assert message =~ "suppressor"

    assert_receive {@stop_event, %{query_count: 2, finding_count: 1},
                    %{report: %{operation: :suppression, findings: [_]}}}

    refute_receive {@aborted_event, _, %{operation: :suppression}}
  end

  defp assert_collect_suppression_failure(suppressor) do
    assert_raise EctoEcho.SuppressionError, fn ->
      EctoEcho.collect(:collect_suppression, [max_occurrences: 1, suppressor: suppressor], fn ->
        emit([1])
        emit([2])
      end)
    end

    refute_receive {@stop_event, _, %{report: %{operation: :collect_suppression}}}
  end

  defp assert_missing_instrumentation_failure({operation, kind, fun}) do
    Process.put(:runs, 0)

    wrapped = fn ->
      Process.put(:runs, Process.get(:runs) + 1)
      fun.()
    end

    case operation do
      :raise -> assert_raise RuntimeError, "application failed", fn -> EctoEcho.observe(operation, [], wrapped) end
      :throw -> assert catch_throw(EctoEcho.observe(operation, [], wrapped)) == :application_failed
      :exit -> assert catch_exit(EctoEcho.observe(operation, [], wrapped)) == :application_failed
    end

    assert Process.get(:runs) == 1
    assert_receive {@failure_event, _, %{operation: ^operation, reason: :instrumentation_unavailable_at_start}}
    assert_receive {@aborted_event, _, %{operation: ^operation, kind: ^kind}}
    refute_receive {@stop_event, _, %{report: %{operation: ^operation}}}
  end

  defp emit(params, overrides \\ []),
    do:
      :telemetry.execute(@query_event, %{}, %{
        repo: EctoEcho.IntegrationRepo,
        source: Keyword.get(overrides, :source, "posts"),
        query: "SELECT * FROM posts WHERE id = $1",
        params: params
      })

  defp restart_instrumentation do
    old = Process.whereis(EctoEcho.Instrumentation)
    GenServer.stop(old)
    await_restart(old, 50)
  end

  defp ensure_instrumentation do
    if EctoEcho.Instrumentation.query_handler_installed?() do
      :ok
    else
      restart_instrumentation()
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
