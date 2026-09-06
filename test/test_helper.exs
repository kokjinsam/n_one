ExUnit.start(formatters: [ExUnit.CLIFormatter, EctoEcho.ExUnit.Formatter])
ExUnit.configure(exclude: [postgres: true])
