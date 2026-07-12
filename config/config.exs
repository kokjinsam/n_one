import Config

if config_env() == :test do
  config :n_one, NOne.IntegrationRepo,
    database: ":memory:",
    pool_size: 1,
    telemetry_prefix: [:n_one_test, :repo],
    log: false

  config :n_one, NOne.TestEndpoint, render_errors: [formats: [text: NOne.TestErrorText], layout: false, log: false]
  config :n_one, repos: [NOne.IntegrationRepo]
end
