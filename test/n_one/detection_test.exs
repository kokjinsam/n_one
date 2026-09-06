defmodule NOne.DetectionTest do
  use ExUnit.Case, async: true

  alias Example.App.Loader

  @event [:n_one_test, :repo, :query]
  @query "SELECT p0.* FROM posts AS p0 WHERE p0.user_id = $1"

  test "parameter variants distinguish identical, varied, and incomplete groups" do
    {_result, identical} =
      NOne.collect(:identical, [max_occurrences: 1, min_parameter_variants: 2], fn ->
        emit(params: [1])
        emit(params: [1])
      end)

    refute NOne.Report.violation?(identical)
    refute NOne.Report.indeterminate?(identical)

    {_result, varied} =
      NOne.collect(:varied, [max_occurrences: 1, min_parameter_variants: 2], fn ->
        emit(params: [1])
        emit(params: [2])
      end)

    assert [%NOne.Finding{unique_param_sets: 2, parameter_pattern: :varied}] = varied.findings

    {_result, incomplete} =
      NOne.collect(:mixed, [max_occurrences: 1, min_parameter_variants: 2], fn ->
        emit(params: [1])
        emit([])
      end)

    assert [] = incomplete.findings

    assert [%NOne.Finding{unique_param_sets: 1, parameter_pattern: :incomplete}] =
             incomplete.indeterminate
  end

  test "an empty parameter list is known and nil or missing parameters are unknown" do
    {_result, known_empty} =
      NOne.collect(:known_empty, [max_occurrences: 1, min_parameter_variants: 2], fn ->
        emit(params: [])
        emit(params: [1])
      end)

    assert [%NOne.Finding{unique_param_sets: 2}] = known_empty.findings

    for metadata <- [[params: nil], []] do
      {_result, report} =
        NOne.collect(:unknown, [max_occurrences: 1, min_parameter_variants: 1], fn ->
          emit(metadata)
          emit(metadata)
        end)

      assert [%NOne.Finding{unique_param_sets: 0, parameter_pattern: :incomplete}] = report.findings
    end
  end

  test "Repo identity separates matching query groups" do
    {_result, report} =
      NOne.collect(:repos, [max_occurrences: 1], fn ->
        emit(repo: NOne.IntegrationRepo, params: [1])
        emit(repo: NOne.SharedPrefixRepo, params: [2])
      end)

    assert report.query_count == 2
    assert report.findings == []
  end

  test "unsupported Unicode identifiers stay distinct and exact repeats remain detectable" do
    first = ~s|SELECT ☃1 FROM (VALUES (11,22)) AS t("☃1", "☃2")|
    second = ~s|SELECT ☃2 FROM (VALUES (11,22)) AS t("☃1", "☃2")|

    {_result, distinct} =
      NOne.collect(:unsupported_identifiers, [max_occurrences: 1], fn ->
        emit(query: first, params: [])
        emit(query: second, params: [])
      end)

    assert distinct.query_count == 2
    assert distinct.findings == []
    assert distinct.indeterminate == []

    {_result, repeated} =
      NOne.collect(:unsupported_identifier_repeat, [max_occurrences: 1], fn ->
        emit(query: first, params: [])
        emit(query: first, params: [])
      end)

    assert [%NOne.Finding{fingerprint: ^first, occurrences: 2}] = repeated.findings
    assert repeated.indeterminate == []
  end

  test "missing call-site and timing metadata do not disable detection" do
    {_result, report} =
      NOne.collect(:diagnostics, [max_occurrences: 1], fn ->
        emit(params: [1])
        emit(params: [2])
      end)

    assert [finding] = report.findings
    assert finding.sample_call_site == nil
    assert finding.total_time == 0
    assert finding.timed_occurrences == 0
  end

  test "a group keeps the first usable application call site and accumulates timing" do
    arguments = [%{password: "filtered-audit-marker"}]
    first = {Loader, :load, arguments, [file: ~c"lib/example/loader.ex", line: 10]}
    retained = {Loader, :load, 1, [file: ~c"lib/example/loader.ex", line: 10]}
    second = {Example.App.Other, :load, 1, [file: ~c"lib/example/other.ex", line: 20]}
    ecto = {Ecto.Repo.Queryable, :execute, 4, [file: ~c"lib/ecto/repo/queryable.ex", line: 1]}

    {_result, report} =
      NOne.collect(
        :diagnostics,
        [max_occurrences: 1, application_modules: [Example.App]],
        fn ->
          emit(params: [1], stacktrace: [ecto, first], total_time: 10)
          emit(params: [2], stacktrace: [second], total_time: 20)
        end
      )

    assert [finding] = report.findings
    assert finding.sample_call_site == retained
    refute inspect(finding.sample_call_site) =~ "filtered-audit-marker"
    assert finding.total_time == 30
    assert finding.timed_occurrences == 2

    message = NOne.Report.message(report)
    assert message =~ "Repo: NOne.IntegrationRepo"
    assert message =~ "parameter pattern: varied"
    assert message =~ "sample call site: Example.App.Loader.load/1"
    assert message =~ "possible N+1 evidence, not proof"
    assert message =~ "Ecto total time"
    assert message =~ "operation elapsed time"
  end

  test "default call-site selection keeps arity without argument values" do
    arguments = [%{password: "default-audit-marker"}, :second]
    frame = {Example.Loader, :load, arguments, [file: ~c"lib/example/loader.ex", line: 10]}

    {_result, report} =
      NOne.collect(:diagnostics, [max_occurrences: 1], fn ->
        emit(params: [1], stacktrace: [frame])
        emit(params: [2], stacktrace: [frame])
      end)

    assert [finding] = report.findings
    assert finding.sample_call_site == {Example.Loader, :load, 2, elem(frame, 3)}
    refute inspect(finding.sample_call_site) =~ "default-audit-marker"

    integer_frame = {Example.Loader, :load, 3, [file: ~c"lib/example/loader.ex", line: 20]}

    {_result, integer_report} =
      NOne.collect(:integer_arity, [max_occurrences: 1], fn ->
        emit(params: [1], stacktrace: [integer_frame])
        emit(params: [2], stacktrace: [integer_frame])
      end)

    assert [%{sample_call_site: ^integer_frame}] = integer_report.findings
  end

  test "nested operations apply their own filters and thresholds" do
    {_result, outer} =
      NOne.collect(:outer, [max_occurrences: 1, min_parameter_variants: 2], fn ->
        {_result, inner} =
          NOne.collect(
            :inner,
            [max_occurrences: 1, min_parameter_variants: 3, ignore_sources: ["ignored"]],
            fn ->
              emit(params: [1])
              emit(params: [2])
              emit(source: "ignored", params: [3])
              emit(source: "ignored", params: [4])
            end
          )

        assert inner.query_count == 4
        assert inner.findings == []
        assert inner.indeterminate == []
      end)

    assert outer.query_count == 4
    assert [%NOne.Finding{source: "ignored"}, %NOne.Finding{source: "posts"}] = outer.findings
  end

  defp emit(overrides) do
    {total_time, overrides} = Keyword.pop(overrides, :total_time)

    metadata =
      [repo: NOne.IntegrationRepo, source: "posts", query: @query]
      |> Keyword.merge(overrides)
      |> Map.new()

    measurements = if is_nil(total_time), do: %{}, else: %{total_time: total_time}
    :telemetry.execute(@event, measurements, metadata)
  end
end
