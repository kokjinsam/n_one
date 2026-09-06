defmodule EctoEcho.OptionalDependencyConsumerTest do
  use ExUnit.Case, async: false

  test "a production consumer compiles without Plug or Phoenix" do
    root = Path.join(System.tmp_dir!(), "ecto_echo_optional_consumer_#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)

    env = [
      {"MIX_ENV", "prod"},
      {"ECTO_ECHO_CONSUMER_BUILD_PATH", Path.join(root, "build")},
      {"ECTO_ECHO_CONSUMER_DEPS_PATH", Path.join(root, "deps")},
      {"ECTO_ECHO_CONSUMER_LOCKFILE", Path.join(root, "mix.lock")}
    ]

    {output, status} =
      System.cmd("mix", ["do", "deps.get", "+", "compile", "--warnings-as-errors"],
        cd: "fixtures/optional_consumer",
        env: env,
        stderr_to_stdout: true
      )

    assert status == 0, output
    refute output =~ "Plug.Conn"
    refute output =~ "Phoenix.Router"
  end
end
