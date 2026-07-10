defmodule NOne.ConfigTest do
  use ExUnit.Case, async: false

  defmodule RepoWithoutTelemetryPrefix do
    @moduledoc false
    def config, do: []
  end

  test "operation options reject malformed values" do
    invalid_options = [
      {[on_violation: :unknown], ~r/on_violation/},
      {[commands: :select], ~r/commands/},
      {[commands: [:select, 1]], ~r/command/},
      {[ignore_sources: :none], ~r/ignore_sources/},
      {[ignore_sources: [123]], ~r/ignore_sources/},
      {[ignore_queries: :none], ~r/ignore_queries/},
      {[ignore_queries: [123]], ~r/ignore_queries/}
    ]

    Enum.each(invalid_options, fn {options, message} ->
      assert_raise ArgumentError, message, fn ->
        NOne.collect("invalid options", options, fn -> :ok end)
      end
    end)

    assert_raise ArgumentError, ~r/keyword list/, fn ->
      NOne.collect("invalid options", %{}, fn -> :ok end)
    end
  end

  test "removed application options fail fast" do
    removed_options = [:mode, :max_repeats, :include, :ignore, :telemetry_events]

    on_exit(fn -> Enum.each(removed_options, &Application.delete_env(:n_one, &1)) end)

    Enum.each(removed_options, fn option ->
      Application.put_env(:n_one, option, :legacy_value)

      assert_raise ArgumentError, ~r/removed v0.1 application option.*#{option}/, fn ->
        NOne.collect("legacy config", [], fn -> :ok end)
      end

      Application.delete_env(:n_one, option)
    end)
  end

  test "configured repos must expose a telemetry prefix" do
    repos = Application.get_env(:n_one, :repos)
    on_exit(fn -> Application.put_env(:n_one, :repos, repos) end)
    Application.put_env(:n_one, :repos, [RepoWithoutTelemetryPrefix])

    assert_raise ArgumentError, ~r/RepoWithoutTelemetryPrefix.*telemetry prefix/, fn ->
      NOne.Config.telemetry_events()
    end
  end
end
