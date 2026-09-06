import Config

config :ecto_echo, logger: config_env() != :test

if config_env() == :test do
  postgres_repos =
    case System.get_env("ECTO_ECHO_POSTGRES_URL") do
      nil ->
        []

      url ->
        config :ecto_echo, EctoEcho.PostgresRepo,
          url: url,
          pool_size: 1,
          telemetry_prefix: [:ecto_echo_test, :postgres_repo],
          log: false

        [EctoEcho.PostgresRepo]
    end

  config :ecto_echo, EctoEcho.IntegrationRepo,
    database: ":memory:",
    pool_size: 1,
    telemetry_prefix: [:ecto_echo_test, :repo],
    stacktrace: true,
    log: false

  config :ecto_echo, EctoEcho.OtherPrefixRepo,
    database: ":memory:",
    pool_size: 1,
    telemetry_prefix: [:ecto_echo_test, :other_repo],
    log: false

  config :ecto_echo, EctoEcho.SharedPrefixRepo,
    database: ":memory:",
    pool_size: 1,
    telemetry_prefix: [:ecto_echo_test, :repo],
    log: false

  config :ecto_echo, EctoEcho.TestEndpoint,
    render_errors: [formats: [text: EctoEcho.TestErrorText], layout: false, log: false]

  config :ecto_echo,
    repos: [EctoEcho.IntegrationRepo, EctoEcho.SharedPrefixRepo, EctoEcho.OtherPrefixRepo] ++ postgres_repos
end
