# EctoEcho

EctoEcho detects repeated executions of exact Ecto SQL within logical operations. A finding is a development diagnostic. It is not proof of an N+1 query or a correctness problem.

## Installation

EctoEcho requires Elixir 1.20 or later.

```elixir
def deps do
  [{:ecto_echo, "~> 0.2", only: [:dev, :test]}]
end
```

Configure every Repo that EctoEcho must observe:

```elixir
config :ecto_echo,
  enabled: true,
  repos: [MyApp.Repo],
  max_occurrences: 3,
  exclude_sources: ["schema_migrations"],
  exclude_queries: [~r/^PRAGMA/],
  logger: config_env() == :dev,
  ex_unit_verbose: false
```

Each Repo must have an Ecto `:telemetry_prefix`. EctoEcho validates and stores one configuration snapshot when its application starts. Unknown or invalid static configuration stops application startup. Configuration changes require an application restart. Module-keyed Repo and Endpoint configuration remains valid.

## Operations

Use `observe/3` at a request, job, command, or event boundary:

```elixir
result =
  EctoEcho.observe("billing.refresh", max_occurrences: 1, fn ->
    Billing.refresh_accounts()
  end)
```

The function runs exactly once. EctoEcho returns its result without change. An application raise, throw, or exit also propagates without change. Invalid operation names or operation options disable observation for that call, but the function still runs once.

EctoEcho publishes completed reports through `[:ecto_echo, :operation, :stop]`. Diagnostic setup, completion, cleanup, reporting, and suppression are best-effort. Their failures do not replace application behavior. Missing instrumentation can cause incomplete or missing diagnostics.

Operations are process-local. Nested queries belong to the inner operation and its enclosing operations. Child-process queries do not propagate automatically.

## Findings

EctoEcho groups observations by `{Repo, Ecto source, exact emitted SQL}`. A group becomes a finding when `occurrences > max_occurrences`. The default threshold is `3`.

A finding contains only:

- A deterministic `EE-` ID derived from the operation, Repo, source, and exact SQL.
- Repo, source, exact SQL in `query`, and occurrence count.
- A `:same`, `:varied`, or `:unavailable` parameter pattern.
- The first usable non-framework call site, when available.
- A suppression reason, when suppressed.

Missing or `nil` parameters are unavailable. An empty parameter list is available. Definite variation takes priority over missing metadata. EctoEcho does not retain raw parameters, full stacktraces, stacktrace arguments, query timing aggregates, or call-site distributions.

Finding IDs use the exact-SQL algorithm. Existing IDs can change. Review any ID-based suppressions when you upgrade to this behavior.

## Logger and structured reports

Set `logger: true` to write one warning for each completed operation with active findings. A report with only suppressed findings does not produce this warning. All completed operations, including operations with zero findings, publish the stop event when reporting is available.

The event measurements contain `query_count`, `finding_count`, and `suppressed_finding_count`. Excluded queries remain in `query_count`.

## Phoenix

Place the plug immediately before the router:

```elixir
plug EctoEcho.Phoenix,
  router: MyAppWeb.Router,
  max_occurrences: 3

plug MyAppWeb.Router
```

The boundary finishes in `before_send`. A normal error response is a completed request and can produce a report. If request execution fails before `before_send`, the application failure stays unchanged. EctoEcho discards an abandoned Phoenix boundary before a later request boundary in the same process. Stable router information produces names such as `GET /projects/:id`.

## ExUnit

Add the formatter beside the CLI formatter:

```elixir
ExUnit.start(formatters: [ExUnit.CLIFormatter, EctoEcho.ExUnit.Formatter])
```

Register each test from a shared setup hook:

```elixir
setup context do
  EctoEcho.ExUnit.register_test(context)
  :ok
end
```

`current_test/0` reads only the current process registration. Operations in other processes can be unattributed. The stable suite summary reports active findings, suppressed findings, and observed operations. Findings never change suite failures or exit status. Set `ex_unit_verbose: true` to include suppressed details and reasons.

## Exclusions and suppressions

Application-level `:exclude_sources` and `:exclude_queries` remove groups from detection. Query exclusions accept exact SQL strings or regular expressions. Per-operation options allow only `:max_occurrences`.

```elixir
defmodule MyApp.EctoEchoSuppressions do
  @behaviour EctoEcho.Suppressor

  @impl true
  def suppress(%EctoEcho.Finding{id: "EE-A391C2D8F410"}) do
    {:suppress, "Dashboard widgets intentionally own separate lookups."}
  end

  def suppress(_finding), do: :keep
end

config :ecto_echo, suppressor: MyApp.EctoEchoSuppressions
```

A suppressor must return `:keep` or `{:suppress, nonblank_reason}`. A valid suppression moves the finding to `suppressed_findings`. An invalid result, blank reason, raise, throw, or exit leaves the finding active.

## Limits

Exact SQL can contain sensitive literal text. Do not put secrets in SQL text or comments.

EctoEcho does not normalize SQL, analyze loops or cardinality, score confidence, rewrite queries, persist reports, profile query time, enforce CI policy, or propagate observations across processes.

## Development

This small library intentionally has no `Justfile`. Mix aliases are its public command interface, as an explicit exception to the parent workspace command policy.

The root `.tool-versions` is authoritative. With asdf 0.16.5 and the required plugins registered:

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
