defmodule EctoEcho.FormatterRegisteredFixtureTest do
  use EctoEcho.Case, async: true

  @event [:ecto_echo_test, :repo, :query]

  test "attributes a caller-related child" do
    fn -> EctoEcho.observe("child operation", [max_occurrences: 1], &repeat/0) end |> Task.async() |> Task.await()
  end

  defp repeat do
    for id <- 1..2 do
      :telemetry.execute(@event, %{}, %{
        repo: EctoEcho.IntegrationRepo,
        source: "fixture",
        query: "SELECT * FROM fixtures WHERE id = $1",
        params: [id]
      })
    end
  end
end

defmodule EctoEcho.FormatterMissingHookFixtureTest do
  use ExUnit.Case, async: true

  @event [:ecto_echo_test, :repo, :query]

  test "keeps an unattributed finding" do
    EctoEcho.observe("unattributed operation", [max_occurrences: 1], fn ->
      for id <- 1..2 do
        :telemetry.execute(@event, %{}, %{
          repo: EctoEcho.IntegrationRepo,
          source: "fixture",
          query: "SELECT * FROM fixtures WHERE id = $1",
          params: [id]
        })
      end
    end)
  end
end
