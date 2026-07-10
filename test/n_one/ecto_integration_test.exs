defmodule NOne.EctoIntegrationTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL

  setup_all do
    start_supervised!(NOne.IntegrationRepo)

    :ok
  end

  test "collect/3 observes real Ecto Repo queries" do
    {_result, report} =
      NOne.collect("reviews.index", [max_occurrences: 1, commands: [:select]], fn ->
        SQL.query!(NOne.IntegrationRepo, "SELECT ? AS id", [1])
        SQL.query!(NOne.IntegrationRepo, "SELECT ? AS id", [2])
      end)

    assert report.query_count == 2

    assert [
             %NOne.Finding{
               command: "SELECT",
               occurrences: 2,
               unique_param_sets: 2
             }
           ] = report.findings
  end
end
