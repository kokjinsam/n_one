import Config

if config_env() == :test do
  postgres_repos =
    case System.get_env("N_ONE_POSTGRES_URL") do
      nil ->
        []

      url ->
        config :n_one, NOne.PostgresRepo,
          url: url,
          pool_size: 1,
          telemetry_prefix: [:n_one_test, :postgres_repo],
          log: false

        [NOne.PostgresRepo]
    end

  config :n_one, NOne.IntegrationRepo,
    database: ":memory:",
    pool_size: 1,
    telemetry_prefix: [:n_one_test, :repo],
    stacktrace: true,
    log: false

  config :n_one, NOne.OtherPrefixRepo,
    database: ":memory:",
    pool_size: 1,
    telemetry_prefix: [:n_one_test, :other_repo],
    log: false

  config :n_one, NOne.SharedPrefixRepo,
    database: ":memory:",
    pool_size: 1,
    telemetry_prefix: [:n_one_test, :repo],
    log: false

  config :n_one, NOne.TestEndpoint, render_errors: [formats: [text: NOne.TestErrorText], layout: false, log: false]

  config :n_one,
    repos: [NOne.IntegrationRepo, NOne.SharedPrefixRepo, NOne.OtherPrefixRepo] ++ postgres_repos
end
