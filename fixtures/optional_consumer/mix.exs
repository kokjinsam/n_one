defmodule EctoEcho.OptionalConsumer.MixProject do
  use Mix.Project

  def project do
    [
      app: :ecto_echo_optional_consumer,
      version: "0.1.0",
      build_path: System.fetch_env!("ECTO_ECHO_CONSUMER_BUILD_PATH"),
      deps_path: System.fetch_env!("ECTO_ECHO_CONSUMER_DEPS_PATH"),
      lockfile: System.fetch_env!("ECTO_ECHO_CONSUMER_LOCKFILE"),
      deps: [
        {:ecto_echo, path: "../.."},
        {:telemetry, path: "../../deps/telemetry", override: true}
      ]
    ]
  end

  def application, do: [extra_applications: [:logger]]
end
