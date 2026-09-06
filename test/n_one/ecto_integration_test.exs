defmodule NOne.EctoIntegrationTest do
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL

  setup_all do
    start_supervised!(NOne.IntegrationRepo)
    start_supervised!(NOne.SharedPrefixRepo)
    start_supervised!(NOne.OtherPrefixRepo)

    SQL.query!(NOne.IntegrationRepo, "CREATE TABLE authors (id INTEGER PRIMARY KEY, name TEXT)", [])

    SQL.query!(
      NOne.IntegrationRepo,
      "CREATE TABLE posts (id INTEGER PRIMARY KEY, title TEXT, author_id INTEGER)",
      []
    )

    SQL.query!(
      NOne.IntegrationRepo,
      "CREATE TABLE identifier_samples (café1 INTEGER, café2 INTEGER, account$tag$one$tag$ INTEGER, account$tag$two$tag$ INTEGER)",
      []
    )

    :ok
  end

  setup do
    SQL.query!(NOne.IntegrationRepo, "DELETE FROM posts", [])
    SQL.query!(NOne.IntegrationRepo, "DELETE FROM authors", [])
    :ok
  end

  test "collect/3 observes real Ecto Repo queries" do
    {_result, report} =
      NOne.collect("reviews.index", [max_occurrences: 1], fn ->
        SQL.query!(NOne.IntegrationRepo, "SELECT ? AS id", [1])
        SQL.query!(NOne.IntegrationRepo, "SELECT ? AS id", [2])
      end)

    assert report.query_count == 2

    assert [
             %NOne.Finding{
               repo: NOne.IntegrationRepo,
               occurrences: 2,
               unique_param_sets: 2
             }
           ] = report.findings
  end

  test "real Ecto parameters distinguish identical and varied executions" do
    {_result, identical} =
      NOne.collect("identical", [max_occurrences: 1, min_parameter_variants: 2], fn ->
        SQL.query!(NOne.IntegrationRepo, "SELECT ? AS id", [1])
        SQL.query!(NOne.IntegrationRepo, "SELECT ? AS id", [1])
      end)

    assert identical.findings == []

    {_result, varied} =
      NOne.collect("varied", [max_occurrences: 1, min_parameter_variants: 2], fn ->
        SQL.query!(NOne.IntegrationRepo, "SELECT ? AS id", [1])
        SQL.query!(NOne.IntegrationRepo, "SELECT ? AS id", [2])
      end)

    assert [%NOne.Finding{parameter_pattern: :varied, unique_param_sets: 2}] = varied.findings
  end

  test "Repos remain separate when they share a query event prefix" do
    {_result, report} =
      NOne.collect("shared prefix", [max_occurrences: 1], fn ->
        SQL.query!(NOne.IntegrationRepo, "SELECT ? AS id", [1])
        SQL.query!(NOne.SharedPrefixRepo, "SELECT ? AS id", [2])
      end)

    assert report.findings == []
  end

  test "Repos remain separate when they use different query event prefixes" do
    {_result, report} =
      NOne.collect("different prefixes", [max_occurrences: 1], fn ->
        SQL.query!(NOne.IntegrationRepo, "SELECT ? AS id", [1])
        SQL.query!(NOne.OtherPrefixRepo, "SELECT ? AS id", [2])
      end)

    assert report.findings == []
  end

  test "different Unicode and dollar-sign identifiers do not form repeated-query findings" do
    assert_distinct_identifiers(
      "SELECT café1 FROM identifier_samples",
      "SELECT café2 FROM identifier_samples"
    )

    assert_distinct_identifiers(
      "SELECT account$tag$one$tag$ FROM identifier_samples",
      "SELECT account$tag$two$tag$ FROM identifier_samples"
    )
  end

  test "line-comment boundaries keep different SQLite queries in separate groups" do
    {_result, report} =
      NOne.collect("line comments", [max_occurrences: 1], fn ->
        assert %{rows: [[3]]} =
                 SQL.query!(NOne.IntegrationRepo, "SELECT 1 -- note\n + 2", [])

        assert %{rows: [[1]]} =
                 SQL.query!(NOne.IntegrationRepo, "SELECT 1 -- note + ?", [])
      end)

    assert report.query_count == 2
    assert report.findings == []
  end

  test "an association loop is detected and preload is the correction" do
    first = NOne.IntegrationRepo.insert!(%NOne.Author{name: "Ada"})
    second = NOne.IntegrationRepo.insert!(%NOne.Author{name: "Grace"})
    NOne.IntegrationRepo.insert!(%NOne.Post{title: "A", author_id: first.id})
    NOne.IntegrationRepo.insert!(%NOne.Post{title: "B", author_id: second.id})

    {_authors, loop_report} =
      NOne.collect("association loop", [max_occurrences: 1, min_parameter_variants: 2], fn ->
        NOne.Author
        |> NOne.IntegrationRepo.all()
        |> Enum.map(&load_posts/1)
      end)

    assert [%NOne.Finding{repo: NOne.IntegrationRepo, source: "posts", parameter_pattern: :varied}] =
             loop_report.findings

    {authors, preload_report} =
      NOne.collect("association preload", [max_occurrences: 1, min_parameter_variants: 2], fn ->
        NOne.Author
        |> NOne.IntegrationRepo.all()
        |> NOne.IntegrationRepo.preload(:posts)
      end)

    assert Enum.all?(authors, &match?([_post], &1.posts))
    assert preload_report.findings == []
    assert preload_report.indeterminate == []
  end

  defp load_posts(author) do
    posts =
      NOne.Post
      |> where([post], post.author_id == ^author.id)
      |> NOne.IntegrationRepo.all()

    %{author | posts: posts}
  end

  defp assert_distinct_identifiers(first, second) do
    {_result, report} =
      NOne.collect("identifier pair", [max_occurrences: 1], fn ->
        SQL.query!(NOne.IntegrationRepo, first, [])
        SQL.query!(NOne.IntegrationRepo, second, [])
      end)

    assert report.query_count == 2
    assert report.findings == []
  end
end
