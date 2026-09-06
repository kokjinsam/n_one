defmodule EctoEcho.MixProject do
  use Mix.Project

  @version "0.2.0"
  @source_url "https://github.com/kokjinsam/n_one"

  def project do
    [
      app: :ecto_echo,
      version: @version,
      elixir: "~> 1.20",
      description: "Detect repeated executions of equivalent Ecto SQL within logical operations.",
      source_url: @source_url,
      homepage_url: @source_url,
      elixirc_paths: elixirc_paths(Mix.env()),
      test_coverage: [ignore_modules: [EctoEcho.IntegrationRepo]],
      dialyzer: [plt_add_apps: [:ex_unit, :mix]],
      aliases: aliases(),
      package: package(),
      docs: docs(),
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {EctoEcho.Application, []}
    ]
  end

  def cli do
    [
      preferred_envs: [check: :test, setup: :dev, "test.postgres": :test]
    ]
  end

  defp deps do
    [
      {:telemetry, "~> 1.3"},
      {:plug, "~> 1.16", optional: true},
      {:phoenix, "~> 1.8.9", optional: true},
      {:code_style, "~> 0.1.0", only: [:dev, :test], runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4.7", only: [:dev, :test], runtime: false},
      {:ecto_sql, "~> 3.14", only: :test},
      {:ecto_sqlite3, "~> 0.24.1", only: :test},
      {:postgrex, "~> 0.22.1", only: :test},
      {:ex_doc, "~> 0.40.0", only: :dev, runtime: false},
      {:styler, "~> 1.11", only: [:dev, :test], runtime: false}
    ]
  end

  defp aliases do
    [
      check: [
        "format --check-formatted",
        "compile --warnings-as-errors",
        "credo --strict",
        "test",
        "dialyzer"
      ],
      setup: ["cmd asdf install erlang", "cmd asdf install elixir", "deps.get"],
      "test.postgres": "test --include postgres test/ecto_echo/postgres_integration_test.exs"
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url}
    ]
  end

  defp docs do
    [
      extras: ["README.md", "CHANGELOG.md"],
      main: "readme",
      source_ref: "v#{@version}",
      source_url: @source_url
    ]
  end
end
