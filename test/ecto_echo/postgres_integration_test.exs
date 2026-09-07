defmodule EctoEcho.PostgresIntegrationTest do
  use EctoEcho.Case, async: false

  alias Ecto.Adapters.SQL

  @moduletag :postgres

  setup_all do
    System.fetch_env!("ECTO_ECHO_POSTGRES_URL")
    start_supervised!(EctoEcho.PostgresRepo)

    case SQL.query(EctoEcho.PostgresRepo, "SELECT 1", [], timeout: 1_000) do
      {:ok, _result} -> :ok
      {:error, _error} -> raise "the PostgreSQL integration database is unavailable"
    end
  end

  test "distinct exact SQL stays separate" do
    read_only(fn ->
      report =
        observe_report("postgres distinct", fn ->
          assert %{rows: [[11]]} = query(~s'SELECT ☃1 FROM (VALUES (11,22)) AS t("☃1", "☃2")', [])
          assert %{rows: [[22]]} = query(~s'SELECT ☃2 FROM (VALUES (11,22)) AS t("☃1", "☃2")', [])
        end)

      assert report.query_count == 2
      assert report.findings == []
    end)
  end

  test "exact repetition retains Repo identity and parameter state" do
    read_only(fn ->
      same =
        observe_report("postgres same", fn ->
          query("SELECT $1::integer", [1])
          query("SELECT $1::integer", [1])
        end)

      assert [
               %EctoEcho.Finding{
                 repo: EctoEcho.PostgresRepo,
                 query: "SELECT $1::integer",
                 occurrences: 2,
                 parameter_pattern: :same
               }
             ] = same.findings

      varied =
        observe_report("postgres varied", fn ->
          query("SELECT $1::integer", [1])
          query("SELECT $1::integer", [2])
        end)

      assert [%{parameter_pattern: :varied}] = varied.findings
    end)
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

  defp read_only(fun) do
    {:error, {:test_complete, result}} =
      EctoEcho.PostgresRepo.transaction(fn ->
        query("SET TRANSACTION READ ONLY", [])
        EctoEcho.PostgresRepo.rollback({:test_complete, fun.()})
      end)

    result
  end

  defp query(statement, params), do: SQL.query!(EctoEcho.PostgresRepo, statement, params)
end
