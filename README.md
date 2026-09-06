# EctoEcho

EctoEcho detects repeated executions of equivalent Ecto SQL within logical operations. A finding is a performance diagnostic. It is not proof of an N+1 query or a correctness problem.

EctoEcho reports a runtime fact from exercised code. A static query-in-loop Credo check reports a separate source-code signal. Use both signals independently.

## Installation

EctoEcho requires Elixir 1.20 or later.

Add EctoEcho to the environments where you want diagnostics:

```elixir
def deps do
  [
    {:ecto_echo, "~> 0.2", only: [:dev, :test]}
  ]
end
```

Configure every Repo that EctoEcho must observe:

```elixir
config :ecto_echo,
  enabled: true,
  repos: [MyApp.Repo],
  max_occurrences: 3,
  application_modules: [MyApp],
  logger: config_env() == :dev
```

Each Repo must have a normal Ecto `:telemetry_prefix`. EctoEcho attaches one handler to each resulting query event. Invalid or unknown static configuration fails when the application starts.

## Operations

Use `observe/3` at a request, job, command, or event boundary:

```elixir
EctoEcho.observe("billing.refresh", fn ->
  Billing.refresh_accounts()
end)
```

The wrapped work runs once. EctoEcho publishes `[:ecto_echo, :operation, :stop]` after a complete observation and returns the application result. Repeated-query findings and diagnostic failures do not replace that result. An application exception, throw, or exit remains unchanged.

Use `collect/3` for programmatic inspection:

```elixir
{result, report} =
  EctoEcho.collect("billing.refresh", [max_occurrences: 1], fn ->
    Billing.refresh_accounts()
  end)
```

`collect/3` does not publish or log the report. It requires instrumentation at entry and throughout the operation. It raises `EctoEcho.ObservationError` when observation is not trustworthy.

Operations are process-local. Nested operations observe their own query sets. A child process needs its own `observe/3` or `collect/3` boundary.

## Findings

EctoEcho groups observations by Repo, Ecto source, and tagged normalized SQL identity. A group becomes a finding only when its occurrence count is greater than `:max_occurrences`. Parameter variation, timing, and callsites do not affect grouping or classification.

A finding contains:

- A stable `EE-` ID derived from the operation, Repo, source, and tagged SQL identity.
- The SQL fingerprint and occurrence count.
- An approximate hashed parameter-set count and a `:same`, `:varied`, or `:incomplete` pattern.
- Up to five sanitized callsites, plus other and unknown occurrence counts.
- Total Ecto query time when it is available.

Missing callsite and timing information is valid and is shown as unavailable.

## Development Logger report

Set `logger: true` in development. EctoEcho writes one warning for an operation with active findings. Set `logger: false` in test so async test output stays deterministic. The structured operation event is independent of Logger.

## Phoenix

Place the plug immediately before the router and pass the router separately from detector options:

```elixir
plug EctoEcho.Phoenix,
  router: MyAppWeb.Router,
  max_occurrences: 3

plug MyAppWeb.Router
```

The boundary starts before router dispatch and finishes in `before_send`, before response transmission. The router gives stable names such as `GET /projects/:id`. If route information is unavailable, EctoEcho uses `METHOD route unavailable`. Existing controller and router failures are preserved. Phoenix and Plug remain optional consumer dependencies.

## ExUnit

Add the formatter beside the CLI formatter:

```elixir
ExUnit.start(
  formatters: [
    ExUnit.CLIFormatter,
    EctoEcho.ExUnit.Formatter
  ]
)
```

Register each test with the required shared setup hook:

```elixir
setup context do
  EctoEcho.ExUnit.register_test(context)
  :ok
end
```

The hook records the test PID, module, name, file, and line. The formatter uses bounded `$callers` and `$ancestors` lookup for child attribution. It does not propagate queries. Unattributed findings remain in the summary.

At suite completion, the formatter always shows active findings, suppressed findings, completed automatic operations, and observation failures. Findings do not change ExUnit failures or exit status. Set `ex_unit_verbose: true` to include suppressed details and reasons.

Private `collect/3` calls do not count as suite coverage. `observe/3` and Phoenix boundaries do.

## Exclusions and suppressions

Use `:exclude_sources` and `:exclude_queries` for broad infrastructure traffic. Query exclusions accept exact SQL strings or regular expressions. Excluded observations still count in `report.query_count`, but they do not enter grouping.

Use a suppressor only after you review a complete finding:

```elixir
defmodule MyApp.EctoEchoSuppressions do
  @behaviour EctoEcho.Suppressor

  @impl true
  def suppress(%EctoEcho.Finding{id: "EE-A391C2D8F410"}) do
    {:suppress, "Dashboard widgets intentionally own separate viewer lookups."}
  end

  def suppress(_finding), do: :keep
end

config :ecto_echo, suppressor: MyApp.EctoEchoSuppressions
```

A suppression must return `:keep` or `{:suppress, non_empty_reason}`. Suppressed findings move to `report.suppressed_findings`; their reasons remain available.

## Privacy and limits

EctoEcho does not retain raw bound parameters, stacktrace arguments, full execution paths, or full stacktraces. Parameter hashes are approximate evidence only.

SQL fingerprints can still contain sensitive literal text from preserved SQL comments or from the complete original-SQL fallback used for malformed or unsupported input. Do not put secrets in SQL text or comments.

EctoEcho uses a small lexical normalizer, not a full SQL parser. It does not perform loop analysis, confidence scoring, result-cardinality analysis, query rewriting, persistence, or profiling. It does not implement a CI failure policy.

## Development

This small library intentionally has no `Justfile`. Mix aliases are its public command interface, as an explicit exception to the parent workspace command policy.

The root `.tool-versions` is authoritative. With asdf 0.16.5 and the required Erlang and Elixir plugins already registered:

```console
mix setup
mix check
mix docs
mix hex.build --unpack --output _build/hex
```

The PostgreSQL integration lane is opt-in:

```console
ECTO_ECHO_POSTGRES_URL='postgresql://user@host/database' mix test.postgres
```

The PostgreSQL database must be available. The normal SQLite integration suite does not require it.
