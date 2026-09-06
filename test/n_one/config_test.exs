defmodule NOne.ConfigTest do
  use ExUnit.Case, async: false

  defmodule RepoWithoutTelemetryPrefix do
    @moduledoc false
    def config, do: []
  end

  test "operation options reject malformed values" do
    invalid_options = [
      {[on_violation: :unknown], ~r/on_violation/},
      {[min_parameter_variants: 0], ~r/min_parameter_variants/},
      {[commands: [:select]], ~r/unknown NOne option.*commands/},
      {[ignore_sources: :none], ~r/ignore_sources/},
      {[ignore_sources: [123]], ~r/ignore_sources/},
      {[ignore_queries: :none], ~r/ignore_queries/},
      {[ignore_queries: [123]], ~r/ignore_queries/},
      {[application_modules: :all], ~r/application_modules/},
      {[application_modules: ["MyApp"]], ~r/application_modules/}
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

  test "parameter variant minimum uses the application default and an operation override" do
    previous = Application.fetch_env(:n_one, :min_parameter_variants)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:n_one, :min_parameter_variants, value)
        :error -> Application.delete_env(:n_one, :min_parameter_variants)
      end
    end)

    Application.put_env(:n_one, :min_parameter_variants, 2)
    assert NOne.Config.new().min_parameter_variants == 2
    assert NOne.Config.new(min_parameter_variants: 3).min_parameter_variants == 3
  end

  test "removed application options fail fast" do
    removed_options = [:mode, :max_repeats, :include, :ignore, :telemetry_events, :commands]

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
