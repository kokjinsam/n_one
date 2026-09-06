defmodule EctoEcho.EctoIntegrationTest do
  use EctoEcho.Case, async: false

  alias Ecto.Adapters.SQL

  setup_all do
    start_supervised!(EctoEcho.IntegrationRepo)
    start_supervised!(EctoEcho.SharedPrefixRepo)
    :ok
  end

  test "real SQLite queries produce one Repo-scoped finding with timing and callsites" do
    {_result, report} =
      EctoEcho.collect("sqlite", [max_occurrences: 1, application_modules: [__MODULE__]], fn ->
        SQL.query!(EctoEcho.IntegrationRepo, "SELECT ? AS id", [1])
        SQL.query!(EctoEcho.IntegrationRepo, "SELECT ? AS id", [2])
      end)

    assert [%EctoEcho.Finding{repo: EctoEcho.IntegrationRepo, occurrences: 2, parameter_pattern: :varied} = finding] =
             report.findings

    assert finding.timed_occurrences == 2
    assert finding.unknown_call_site_occurrences == 2
  end

  test "Repos that share a Telemetry prefix remain separate" do
    {_result, report} =
      EctoEcho.collect("repos", [max_occurrences: 1], fn ->
        SQL.query!(EctoEcho.IntegrationRepo, "SELECT ? AS id", [1])
        SQL.query!(EctoEcho.SharedPrefixRepo, "SELECT ? AS id", [2])
      end)

    assert report.query_count == 2
    assert report.findings == []
  end
end
