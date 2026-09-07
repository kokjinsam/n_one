defmodule EctoEcho.EctoIntegrationTest do
  use EctoEcho.Case, async: false

  alias Ecto.Adapters.SQL

  setup_all do
    start_supervised!(EctoEcho.IntegrationRepo)
    start_supervised!(EctoEcho.SharedPrefixRepo)
    :ok
  end

  test "real SQLite queries produce an exact-SQL finding" do
    report =
      observe_report("sqlite", fn ->
        SQL.query!(EctoEcho.IntegrationRepo, "SELECT ? AS id", [1])
        SQL.query!(EctoEcho.IntegrationRepo, "SELECT ? AS id", [2])
      end)

    assert [
             %EctoEcho.Finding{
               repo: EctoEcho.IntegrationRepo,
               query: "SELECT ? AS id",
               occurrences: 2,
               parameter_pattern: :varied
             }
           ] = report.findings
  end

  test "Repos that share a Telemetry prefix remain separate" do
    report =
      observe_report("repos", fn ->
        SQL.query!(EctoEcho.IntegrationRepo, "SELECT ? AS id", [1])
        SQL.query!(EctoEcho.SharedPrefixRepo, "SELECT ? AS id", [2])
      end)

    assert report.query_count == 2
    assert report.findings == []
  end

  defp observe_report(operation, fun) do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:ecto_echo, :operation, :stop], &__MODULE__.forward/4, self())
    EctoEcho.observe(operation, [max_occurrences: 1], fun)
    assert_receive {:report, report}
    :telemetry.detach(id)
    report
  end

  def forward(_event, _measurements, %{report: report}, pid), do: send(pid, {:report, report})
end
