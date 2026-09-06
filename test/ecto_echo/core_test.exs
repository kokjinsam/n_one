defmodule EctoEcho.CoreTest do
  use EctoEcho.Case

  @event [:ecto_echo_test, :repo, :query]
  @query "SELECT p0.* FROM posts AS p0 WHERE p0.user_id = $1"

  defmodule KeepSuppressor do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(_finding), do: :keep
  end

  defmodule ReasonedSuppressor do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(finding), do: {:suppress, "Reviewed #{finding.id} as intentional batching."}
  end

  defmodule BrokenSuppressor do
    @moduledoc false
    @behaviour EctoEcho.Suppressor

    def suppress(_finding), do: {:suppress, ""}
  end

  test "collect groups by Repo, source, and tagged SQL identity only" do
    {_result, report} =
      EctoEcho.collect("posts.load", [max_occurrences: 1, application_modules: [__MODULE__]], fn ->
        emit(params: [1], stacktrace: [frame(__MODULE__, :first, 10)])
        emit(params: [2], stacktrace: [frame(__MODULE__, :second, 20)])
        emit(repo: EctoEcho.SharedPrefixRepo, params: [3])
        emit(source: "comments", params: [4])
        emit(query: "SELECT 2", params: [5])
      end)

    assert report.query_count == 5
    assert [%EctoEcho.Finding{occurrences: 2, parameter_pattern: :varied} = finding] = report.findings
    assert Enum.map(finding.call_sites, & &1.line) == [10, 20]

    retained_occurrences = finding.call_sites |> Enum.map(& &1.occurrences) |> Enum.sum()

    assert retained_occurrences + finding.other_call_site_occurrences + finding.unknown_call_site_occurrences ==
             finding.occurrences
  end

  test "same parameters still form a finding and missing parameters are incomplete" do
    {_result, same} =
      EctoEcho.collect(:same, [max_occurrences: 1], fn ->
        emit(params: [1])
        emit(params: [1])
      end)

    assert [%{unique_param_sets: 1, parameter_pattern: :same}] = same.findings

    {_result, incomplete} =
      EctoEcho.collect(:incomplete, [max_occurrences: 1], fn ->
        emit(params: [1])
        emit(params: nil)
      end)

    assert [%{unique_param_sets: 1, parameter_pattern: :incomplete}] = incomplete.findings
    refute inspect(incomplete) =~ "[1]"
  end

  test "callsite retention is bounded, sanitized, and deterministic" do
    secret = %{password: "do-not-retain"}
    sites = for line <- 1..6, do: {__MODULE__, :load, [secret], [file: ~c"lib/example.ex", line: line, column: 99]}

    {_result, report} =
      EctoEcho.collect(:sites, [max_occurrences: 1, application_modules: [__MODULE__]], fn ->
        Enum.each(sites, &emit(params: [], stacktrace: [&1]))
        emit(params: [])
      end)

    [finding] = report.findings

    assert [
             %EctoEcho.CallSite{},
             %EctoEcho.CallSite{},
             %EctoEcho.CallSite{},
             %EctoEcho.CallSite{},
             %EctoEcho.CallSite{}
           ] = finding.call_sites

    assert Enum.all?(finding.call_sites, &(&1.arity == 1 and &1.file == "lib/example.ex"))
    assert finding.other_call_site_occurrences == 1
    assert finding.unknown_call_site_occurrences == 1
    retained_occurrences = finding.call_sites |> Enum.map(& &1.occurrences) |> Enum.sum()
    assert retained_occurrences + 2 == finding.occurrences
    refute inspect(finding) =~ "do-not-retain"
    refute inspect(finding) =~ "column"
  end

  test "threshold, exclusions, stable IDs, and operation identity are deterministic" do
    options = [max_occurrences: 1, exclude_sources: ["migrations"], exclude_queries: ["SELECT 1", ~r/audits/]]

    run = fn operation ->
      operation
      |> EctoEcho.collect(options, fn ->
        emit(params: [1])
        emit(params: [2])
        emit(source: "migrations")
        emit(query: "SELECT 1")
        emit(query: "SELECT * FROM audits")
      end)
      |> elem(1)
    end

    first = run.(:stable)
    second = run.(:stable)
    changed = run.(:changed)
    assert first.query_count == 5
    assert [one] = first.findings
    assert [two] = second.findings
    assert one.id == two.id
    assert one.id =~ ~r/^EE-[A-F0-9]{12}$/
    assert one.id != hd(changed.findings).id
  end

  test "suppressions run after finding construction and preserve a reason" do
    report = repeated_report(suppressor: ReasonedSuppressor)
    assert report.findings == []
    assert [%{suppression_reason: reason}] = report.suppressed_findings
    assert reason =~ "intentional batching"
    assert repeated_report(suppressor: KeepSuppressor).findings != []
    assert_raise EctoEcho.SuppressionError, ~r/empty reason/, fn -> repeated_report(suppressor: BrokenSuppressor) end
  end

  test "collect validates public contracts" do
    assert_raise ArgumentError, ~r/operation name/, fn -> EctoEcho.collect({:unstable, 1}, [], fn -> :ok end) end

    assert_raise ArgumentError, ~r/operation name/, fn -> EctoEcho.observe({:unstable, 1}, [], fn -> :ok end) end

    assert_raise ArgumentError, ~r/unknown EctoEcho operation/, fn ->
      EctoEcho.collect(:x, [on_violation: :raise], fn -> :ok end)
    end

    assert_raise ArgumentError, ~r/max_occurrences/, fn -> EctoEcho.collect(:x, [max_occurrences: 0], fn -> :ok end) end
  end

  test "nested and child-process observation remain process-local" do
    {_result, outer} =
      EctoEcho.collect(:outer, [max_occurrences: 1], fn ->
        {_result, inner} =
          EctoEcho.collect(:inner, [max_occurrences: 2], fn ->
            emit(params: [1])
            emit(params: [2])
          end)

        assert inner.findings == []
        fn -> emit(params: [3]) end |> Task.async() |> Task.await()
      end)

    assert [%{occurrences: 2}] = outer.findings
    assert outer.query_count == 2
  end

  test "text output contains actionable evidence" do
    text = EctoEcho.Text.format_report(repeated_report())
    assert text =~ "EctoEcho found 1"
    assert text =~ "EE-"
    assert text =~ "Repo: EctoEcho.IntegrationRepo"
    assert text =~ "SQL: SELECT"
    assert text =~ "Occurrences: 2"
    assert text =~ "Parameter evidence"
    assert text =~ "Call sites: unavailable"
    assert text =~ "Ecto query time"
  end

  defp repeated_report(options \\ []) do
    :repeated
    |> EctoEcho.collect([max_occurrences: 1] ++ options, fn ->
      emit(params: [1])
      emit(params: [2])
    end)
    |> elem(1)
  end

  defp emit(overrides) do
    {total_time, overrides} = Keyword.pop(overrides, :total_time)
    metadata = [repo: EctoEcho.IntegrationRepo, source: "posts", query: @query] |> Keyword.merge(overrides) |> Map.new()
    measurements = if total_time, do: %{total_time: total_time}, else: %{}
    :telemetry.execute(@event, measurements, metadata)
  end

  defp frame(module, function, line), do: {module, function, 0, [file: ~c"lib/example.ex", line: line]}
end
