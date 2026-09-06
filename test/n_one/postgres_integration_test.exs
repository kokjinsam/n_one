defmodule NOne.PostgresIntegrationTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL

  @moduletag :postgres

  setup_all do
    System.fetch_env!("N_ONE_POSTGRES_URL")
    start_supervised!(NOne.PostgresRepo)

    case SQL.query(NOne.PostgresRepo, "SELECT 1", [], timeout: 1_000) do
      {:ok, _result} -> :ok
      {:error, _error} -> raise "the PostgreSQL integration database is unavailable"
    end

    :ok
  end

  test "unsupported identifiers remain distinct in real PostgreSQL events" do
    read_only(fn ->
      {_result, report} =
        NOne.collect("postgres distinct identifiers", [max_occurrences: 1], fn ->
          assert %{rows: [[11]]} =
                   query(~s'SELECT ☃1 FROM (VALUES (11,22)) AS t("☃1", "☃2")', [])

          assert %{rows: [[22]]} =
                   query(~s'SELECT ☃2 FROM (VALUES (11,22)) AS t("☃1", "☃2")', [])
        end)

      assert report.query_count == 2
      assert report.findings == []
      assert report.indeterminate == []
    end)
  end

  test "an exact repetition includes the PostgreSQL Repo identity" do
    read_only(fn ->
      sql = ~s'SELECT ☃1 FROM (VALUES (11,22)) AS t("☃1", "☃2")'

      {_result, report} =
        NOne.collect("postgres exact repetition", [max_occurrences: 1], fn ->
          query(sql, [])
          query(sql, [])
        end)

      assert report.query_count == 2
      assert report.indeterminate == []

      assert [
               %NOne.Finding{
                 repo: NOne.PostgresRepo,
                 occurrences: 2
               }
             ] = report.findings
    end)
  end

  test "real PostgreSQL parameters distinguish identical and varied executions" do
    read_only(fn ->
      {_result, identical} =
        NOne.collect(
          "postgres identical parameters",
          [max_occurrences: 1, min_parameter_variants: 2],
          fn ->
            query("SELECT $1::integer", [1])
            query("SELECT $1::integer", [1])
          end
        )

      assert identical.query_count == 2
      assert identical.findings == []
      assert identical.indeterminate == []

      {_result, varied} =
        NOne.collect(
          "postgres varied parameters",
          [max_occurrences: 1, min_parameter_variants: 2],
          fn ->
            query("SELECT $1::integer", [1])
            query("SELECT $1::integer", [2])
          end
        )

      assert varied.query_count == 2
      assert varied.indeterminate == []

      assert [
               %NOne.Finding{
                 repo: NOne.PostgresRepo,
                 occurrences: 2,
                 parameter_pattern: :varied,
                 unique_param_sets: 2
               }
             ] = varied.findings
    end)
  end

  test "real PostgreSQL query events include timing measurements" do
    read_only(fn ->
      {_result, report} =
        NOne.collect("postgres timing", [max_occurrences: 1], fn ->
          query("SELECT 1", [])
          query("SELECT 1", [])
        end)

      assert [finding] = report.findings
      assert finding.timed_occurrences == 2
      assert finding.total_time >= 0
    end)
  end

  defp read_only(fun) do
    {:error, {:test_complete, result}} =
      NOne.PostgresRepo.transaction(fn ->
        query("SET TRANSACTION READ ONLY", [])
        NOne.PostgresRepo.rollback({:test_complete, fun.()})
      end)

    result
  end

  defp query(statement, params), do: SQL.query!(NOne.PostgresRepo, statement, params)
end
