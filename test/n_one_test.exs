defmodule NOneTest do
  use ExUnit.Case, async: true

  @event [:n_one_test, :repo, :query]

  test "collect/3 reports fingerprints that exceed the maximum occurrences" do
    {result, report} =
      NOne.collect("reviews.index", [max_occurrences: 1], fn ->
        emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [1])
        emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [2])
        :ok
      end)

    assert result == :ok
    assert report.operation == "reviews.index"
    assert report.query_count == 2

    assert [
             %NOne.Finding{
               occurrences: 2,
               source: "users",
               command: "SELECT",
               unique_param_sets: 2
             }
           ] = report.findings
  end

  test "collect/3 ignores telemetry from other processes" do
    {_result, report} =
      NOne.collect("reviews.index", [max_occurrences: 1], fn ->
        task =
          Task.async(fn ->
            emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [1])
          end)

        Task.await(task)
        emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [2])
      end)

    assert report.query_count == 1
    assert report.findings == []
  end

  test "captured context lets child-process queries join the operation" do
    {_result, report} =
      NOne.collect("reviews.index", [max_occurrences: 1], fn ->
        context = NOne.capture_context()

        fn ->
          NOne.with_context(context, fn ->
            emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [1])
            emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [2])
          end)
        end
        |> Task.async()
        |> Task.await()
      end)

    assert report.query_count == 2
    assert [%NOne.Finding{occurrences: 2}] = report.findings
  end

  test "nested operations both observe queries from the inner operation" do
    {_result, outer_report} =
      NOne.collect("request", [max_occurrences: 1], fn ->
        {_result, inner_report} =
          NOne.collect("context call", [max_occurrences: 1], fn ->
            emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [1])
            emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [2])
          end)

        send(self(), {:inner_report, inner_report})
      end)

    assert_receive {:inner_report, %NOne.Report{} = inner_report}
    assert inner_report.query_count == 2
    assert [%NOne.Finding{occurrences: 2}] = inner_report.findings
    assert outer_report.query_count == 2
    assert [%NOne.Finding{occurrences: 2}] = outer_report.findings
  end

  test "concurrent operations share one query handler and remain isolated" do
    parent = self()

    tasks =
      Enum.map(1..20, fn id ->
        Task.async(fn ->
          NOne.collect("request #{id}", [max_occurrences: 1], fn ->
            send(parent, {:ready, self()})

            receive do
              :emit ->
                emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [id])
                emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [id + 100])
            end
          end)
        end)
      end)

    Enum.each(tasks, fn _task -> assert_receive {:ready, _pid} end)

    assert [_handler] = :telemetry.list_handlers(@event)

    Enum.each(tasks, &send(&1.pid, :emit))

    reports = Enum.map(tasks, fn task -> task |> Task.await() |> elem(1) end)

    assert Enum.all?(reports, &(&1.query_count == 2))
    assert Enum.all?(reports, &match?([%NOne.Finding{occurrences: 2}], &1.findings))
  end

  test "filters findings without changing the observed query count" do
    {_result, report} =
      NOne.collect(
        "reviews.index",
        [
          max_occurrences: 1,
          commands: ["select"],
          ignore_sources: ["schema_migrations"],
          ignore_queries: ["SELECT 1", ~r/FROM audits/]
        ],
        fn ->
          emit_query("UPDATE users SET active = TRUE", [])
          emit_query("UPDATE users SET active = TRUE", [])
          emit_query("SELECT * FROM schema_migrations", [], "schema_migrations")
          emit_query("SELECT * FROM schema_migrations", [], "schema_migrations")
          emit_query("SELECT 1", [], nil)
          emit_query("SELECT 1", [], nil)
          emit_query("SELECT * FROM audits", [], "audits")
          emit_query("SELECT * FROM audits", [], "audits")
          emit_query("SELECT * FROM users WHERE id = $1", [1])
          emit_query("SELECT * FROM users WHERE id = $1", [2])
        end
      )

    assert report.query_count == 10

    assert [
             %NOne.Finding{
               command: "SELECT",
               source: "users",
               occurrences: 2,
               unique_param_sets: 2
             }
           ] = report.findings
  end

  test "rejects removed operation options instead of silently ignoring them" do
    assert_raise ArgumentError, ~r/unknown NOne option.*max_repeats/, fn ->
      NOne.collect("reviews.index", [max_repeats: 1], fn -> :ok end)
    end
  end

  test "requires at least one allowed occurrence" do
    assert_raise ArgumentError, ~r/max_occurrences.*positive integer/, fn ->
      NOne.collect("reviews.index", [max_occurrences: 0], fn -> :ok end)
    end
  end

  test "raise enforcement fails closed when observation failed" do
    report = %NOne.Report{
      operation: "reviews.index",
      observation_errors: ["query handler failed"]
    }

    assert_raise NOne.ObservationError, ~r/NOne could not observe "reviews.index" reliably/, fn ->
      NOne.enforce!(report, on_violation: :raise)
    end
  end

  test "operation context is restored when the wrapped function raises" do
    assert_raise RuntimeError, "boom", fn ->
      NOne.collect("reviews.index", [], fn -> raise "boom" end)
    end

    assert %NOne.Context{operations: []} = NOne.capture_context()
  end

  test "watch/3 raises in raise mode when repeated queries are found" do
    assert_raise NOne.Violation, ~r/NOne detected 1 repeated query/, fn ->
      NOne.watch(
        "reviews.index",
        [max_occurrences: 1, on_violation: :raise],
        fn ->
          emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [1])
          emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [2])
        end
      )
    end
  end

  test "watch/3 returns the wrapped result when no repeated queries are found" do
    assert {:ok, 42} =
             NOne.watch(
               "reviews.show",
               [max_occurrences: 1, on_violation: :raise],
               fn ->
                 emit_query("SELECT u0.* FROM users AS u0 WHERE u0.id = $1", [1])
                 {:ok, 42}
               end
             )
  end

  defp emit_query(query, params, source \\ "users") do
    :telemetry.execute(@event, %{query_time: 1}, %{query: query, params: params, source: source})
  end
end
