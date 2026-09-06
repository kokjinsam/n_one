defmodule EctoEcho.ConfigTest do
  use EctoEcho.Case, async: false

  defmodule RepoWithoutPrefix do
    @moduledoc false
    def config, do: []
  end

  test "configuration accepts only supported keys and strict values" do
    for {options, message} <- [
          {[max_occurrences: 0], ~r/max_occurrences/},
          {[exclude_sources: :all], ~r/exclude_sources/},
          {[exclude_sources: [1]], ~r/exclude_sources/},
          {[exclude_queries: [1]], ~r/exclude_queries/},
          {[application_modules: ["App"]], ~r/application_modules/},
          {[suppressor: "module"], ~r/suppressor/},
          {[sample_call_site: true], ~r/unknown/}
        ] do
      assert_raise ArgumentError, message, fn -> EctoEcho.Config.new(options) end
    end
  end

  test "invalid static configuration fails clearly" do
    previous = Application.get_all_env(:ecto_echo)

    on_exit(fn ->
      for {key, _value} <- Application.get_all_env(:ecto_echo), do: Application.delete_env(:ecto_echo, key)
      for {key, value} <- previous, do: Application.put_env(:ecto_echo, key, value)
    end)

    Application.put_env(:ecto_echo, :on_violation, :raise)

    assert_raise ArgumentError,
                 ~r/removed EctoEcho configuration.*on_violation/,
                 &EctoEcho.Config.validate_application_env!/0

    Application.delete_env(:ecto_echo, :on_violation)
    Application.put_env(:ecto_echo, :logger, :sometimes)
    assert_raise ArgumentError, ~r/logger.*boolean/, &EctoEcho.Config.validate_application_env!/0
  end

  test "configured Repos require a Telemetry prefix" do
    previous = Application.get_env(:ecto_echo, :repos)
    on_exit(fn -> Application.put_env(:ecto_echo, :repos, previous) end)
    Application.put_env(:ecto_echo, :repos, [RepoWithoutPrefix])
    assert_raise ArgumentError, ~r/non-empty atom telemetry prefix/, &EctoEcho.Config.telemetry_events/0
  end
end
