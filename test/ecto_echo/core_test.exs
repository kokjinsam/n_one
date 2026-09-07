defmodule SampleApp.Loader do
  @moduledoc false
end

defmodule EctoEcho.CoreTest do
  use EctoEcho.Case, async: false

  @event [:ecto_echo_test, :repo, :query]
  @query "SELECT p0.* FROM posts AS p0 WHERE p0.user_id = $1"

  test "groups by Repo, source, and exact SQL" do
    secret = %{password: "do-not-retain"}

    report =
      observe_report("posts.load", [max_occurrences: 1], fn ->
        emit(params: [1], stacktrace: [frame(Ecto.Query, :run, 5), frame(SampleApp.Loader, :first, 10, [secret])])
        emit(params: [2], stacktrace: [frame(SampleApp.Loader, :second, 20)])
        emit(repo: EctoEcho.SharedPrefixRepo, params: [3])
        emit(source: "comments", params: [4])
        emit(query: @query <> " ", params: [5])
      end)

    assert report.query_count == 5
    assert [%EctoEcho.Finding{query: @query, occurrences: 2, parameter_pattern: :varied} = finding] = report.findings

    assert %EctoEcho.CallSite{module: SampleApp.Loader, function: :first, arity: 1, file: "lib/example.ex", line: 10} =
             finding.call_site

    refute Map.has_key?(finding, :fingerprint)
    refute Map.has_key?(finding, :call_sites)
    refute inspect(finding) =~ "do-not-retain"
  end

  test "tracks same, unavailable, and definite varied parameters with minimal state" do
    same =
      observe_report(:same, [max_occurrences: 1], fn ->
        emit(params: [])
        emit(params: [])
      end)

    assert [%{parameter_pattern: :same}] = same.findings

    unavailable =
      observe_report(:unavailable, [max_occurrences: 1], fn ->
        emit([])
        emit(params: nil)
      end)

    assert [%{parameter_pattern: :unavailable}] = unavailable.findings

    varied =
      observe_report(:varied, [max_occurrences: 1], fn ->
        emit([])
        emit(params: [1])
        emit(params: [2])
      end)

    assert [%{parameter_pattern: :varied}] = varied.findings
    refute inspect(varied) =~ "first_hash"
    refute inspect(varied) =~ "params"
  end

  test "threshold, exclusions, IDs, and query counts are deterministic" do
    config = EctoEcho.Config.snapshot()

    :persistent_term.put({EctoEcho.Config, :snapshot}, %{
      config
      | exclude_sources: ["migrations"],
        exclude_queries: ["SELECT 1", ~r/audits/]
    })

    on_exit(fn -> :persistent_term.put({EctoEcho.Config, :snapshot}, config) end)

    run = fn operation ->
      observe_report(operation, [max_occurrences: 1], fn ->
        emit(params: [1])
        emit(params: [2])
        emit(source: "migrations")
        emit(query: "SELECT 1")
        emit(query: "SELECT * FROM audits")
      end)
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

  test "nested observation includes inner queries and child queries stay separate" do
    handler = attach_reports()

    EctoEcho.observe(:outer, [max_occurrences: 1], fn ->
      EctoEcho.observe(:inner, [max_occurrences: 2], fn ->
        emit(params: [1])
        emit(params: [2])
      end)

      fn -> emit(params: [3]) end |> Task.async() |> Task.await()
    end)

    assert_receive {:report, %{operation: :inner, findings: []}}
    assert_receive {:report, %{operation: :outer, query_count: 2, findings: [%{occurrences: 2}]}}
    :telemetry.detach(handler)
  end

  test "text output contains only the retained evidence" do
    text =
      :text
      |> observe_report([max_occurrences: 1], fn ->
        emit(params: [1])
        emit(params: [2])
      end)
      |> EctoEcho.Text.format_report()

    assert text =~ "EctoEcho found 1"
    assert text =~ "SQL: #{@query}"
    assert text =~ "Parameter evidence: varied"
    assert text =~ "Call site: unavailable"
    refute text =~ "query time"
  end

  defp observe_report(operation, options, fun) do
    handler = attach_reports()
    EctoEcho.observe(operation, options, fun)
    assert_receive {:report, report}
    :telemetry.detach(handler)
    report
  end

  defp attach_reports do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:ecto_echo, :operation, :stop], &__MODULE__.forward/4, self())
    id
  end

  def forward(_event, _measurements, %{report: report}, pid), do: send(pid, {:report, report})

  defp emit(overrides) do
    metadata = [repo: EctoEcho.IntegrationRepo, source: "posts", query: @query] |> Keyword.merge(overrides) |> Map.new()
    :telemetry.execute(@event, %{}, metadata)
  end

  defp frame(module, function, line, arity_or_args \\ 0),
    do: {module, function, arity_or_args, [file: ~c"lib/example.ex", line: line, column: 99]}
end
