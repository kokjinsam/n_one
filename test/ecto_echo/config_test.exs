defmodule EctoEcho.ConfigTest do
  use EctoEcho.Case, async: false

  defmodule RepoWithoutPrefix do
    @moduledoc false
    def config, do: []
  end

  test "only max_occurrences is valid per operation" do
    assert {:ok, %{max_occurrences: 2}} = EctoEcho.Config.operation(max_occurrences: 2)
    assert :error = EctoEcho.Config.operation(exclude_sources: [])
    assert :error = EctoEcho.Config.operation(suppressor: __MODULE__)
    assert :error = EctoEcho.Config.operation(max_occurrences: 0)
    assert :error = EctoEcho.Config.operation(:not_a_keyword_list)
  end

  test "configuration is a startup snapshot" do
    original_env = Application.get_env(:ecto_echo, :max_occurrences)
    original = EctoEcho.Config.snapshot()

    on_exit(fn ->
      restore_env(:max_occurrences, original_env)
      :persistent_term.put({EctoEcho.Config, :snapshot}, original)
    end)

    Application.put_env(:ecto_echo, :max_occurrences, 99)
    assert EctoEcho.Config.snapshot().max_occurrences == original.max_occurrences
  end

  test "invalid static configuration fails when loaded" do
    original_env = Application.get_all_env(:ecto_echo)
    original = EctoEcho.Config.snapshot()

    on_exit(fn ->
      for {key, _value} <- Application.get_all_env(:ecto_echo), do: Application.delete_env(:ecto_echo, key)
      for {key, value} <- original_env, do: Application.put_env(:ecto_echo, key, value)
      :persistent_term.put({EctoEcho.Config, :snapshot}, original)
    end)

    Application.put_env(:ecto_echo, :unknown_detector_option, true)
    assert_raise ArgumentError, ~r/unknown EctoEcho configuration/, &EctoEcho.Config.load!/0
    Application.delete_env(:ecto_echo, :unknown_detector_option)
    Application.put_env(:ecto_echo, :logger, :sometimes)
    assert_raise ArgumentError, ~r/logger.*boolean/, &EctoEcho.Config.load!/0
  end

  test "module-keyed Repo and Endpoint configuration remains valid" do
    assert %EctoEcho.Config{} = EctoEcho.Config.load!()
  end

  test "configured Repos require a Telemetry prefix" do
    previous = Application.get_env(:ecto_echo, :repos)
    original = EctoEcho.Config.snapshot()

    on_exit(fn ->
      restore_env(:repos, previous)
      :persistent_term.put({EctoEcho.Config, :snapshot}, original)
    end)

    Application.put_env(:ecto_echo, :repos, [RepoWithoutPrefix])
    assert_raise ArgumentError, ~r/non-empty atom telemetry prefix/, &EctoEcho.Config.load!/0
  end

  defp restore_env(key, nil), do: Application.delete_env(:ecto_echo, key)
  defp restore_env(key, value), do: Application.put_env(:ecto_echo, key, value)
end
