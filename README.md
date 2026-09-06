# NOne

Detect repeated Ecto query fingerprints inside process-local operation boundaries.

## Install

```elixir
{:n_one, "~> 0.2.0"}
```

Keep the library available in every compile environment, then enable query
instrumentation only where you want it:

```elixir
config :n_one,
  enabled: config_env() in [:dev, :test],
  repos: [MyApp.Repo],
  on_violation: :raise,
  max_occurrences: 3,
  min_parameter_variants: 1
```

NOne installs one query handler for each configured Repo event. Individual
operations do not attach global Telemetry handlers.

When `enabled: false`, `watch/3` is an inert boundary that only runs the wrapped
function. `collect/3` and enabled `watch/3` raise `NOne.ObservationError` when
instrumentation is unavailable.

## Operation boundaries

```elixir
NOne.watch("reviews.index", [max_occurrences: 1], fn ->
  Reviews.list_reviews(workspace)
end)
```

`max_occurrences: 1` allows the first query and reports the second occurrence
of the same fingerprint. `min_parameter_variants` is a positive integer and
defaults to `1`. Set it to `2` when a repeated group must also contain at least
two approximate parameter variants. Parameter hashes provide approximate
variant counts. NOne does not retain parameter values.

Use `NOne.collect/3` when you want the report instead of automatic enforcement.
The report contains confirmed `findings` and explicit `indeterminate` groups.
An indeterminate group exceeded `max_occurrences`, but missing parameter
metadata could change a result that is below `min_parameter_variants`.

Operations are process-local. Queries executed by a child task or another
process are not part of the boundary. Nested operations in the same process
both observe queries emitted by the inner operation.

## Phoenix

Place `NOne.Phoenix` immediately before your router in the endpoint:

```elixir
plug NOne.Phoenix
plug MyAppWeb.Router
```

The request lifecycle is:

1. `NOne.Instrumentation` installs one global handler for the configured Repo
   query events.
2. `NOne.Phoenix` opens a process-local operation when the request enters the
   plug.
3. Repo Telemetry events emitted in that process record queries in the active
   operation.
4. The plug's `before_send` callback finishes the operation and enforces its
   report before the response is transmitted.
5. If the controller or router already failed, the Phoenix router exception
   event cancels the operation before error rendering.

The plug opens a process-local operation and finishes it in a `before_send`
callback. With the default `:raise` policy, repeated queries raise
`NOne.Violation` before a successful response is transmitted.

If a controller or router already raised, the Phoenix router exception event
cancels the operation before error rendering. That original exception remains
the reported failure, and the idempotent response callback does not enforce the
operation again.

`:log` and `:telemetry` report findings while allowing the response. `:off` and
`enabled: false` bypass the plug entirely. Phoenix uses the same application
policy as manual boundaries; there is no nested Phoenix configuration.

The operation covers work in the request process. LiveView events, channels,
jobs, and spawned tasks run in other processes and are not included.

## Filtering

Operation options use explicit shapes:

```elixir
NOne.watch(
  "reviews.index",
  [
    ignore_sources: ["schema_migrations"],
    ignore_queries: [~r/health_check/]
  ],
  fn -> Reviews.list_reviews(workspace) end
)
```

Ignored queries still contribute to `report.query_count`; filtering controls
findings, not the observed total.

## Report details

NOne groups queries by Repo, Ecto source, and SQL fingerprint. Two Repos never
share a group, even when they use the same Telemetry event prefix. A finding
reports:

- Repo and source.
- Occurrence count and approximate known parameter-variant count.
- A `same`, `varied`, or `incomplete` parameter pattern. Varied parameters are
  possible N+1 evidence, not proof.
- The first usable application call-site frame as a sample, when Ecto supplies
  stack metadata. NOne keeps the frame arity and location, but it does not keep
  argument values.
- Accumulated Ecto `total_time` in native units and the number of timed
  occurrences. The formatted message converts this value to microseconds and
  keeps it separate from operation elapsed time.

Enable Ecto stack metadata on a Repo when you want sample call sites:

```elixir
config :my_app, MyApp.Repo, stacktrace: true
```

Use `application_modules: [MyApp]` on an operation or in the application
configuration to restrict call-site selection to those module namespaces.
Call sites do not affect grouping. Missing call-site or timing metadata does
not disable detection.

When parameter metadata is absent or `nil`, NOne marks that occurrence as
unknown. An empty list is a known parameter set. A minimum of `1` keeps
occurrence-based detection active when parameter metadata is unavailable. For
a larger minimum, enough known variants confirm a finding. If missing values
could change a below-threshold result, `collect/3` returns an indeterminate
group. The ExUnit helper fails on that result. `watch/3` applies its configured
action for both categories when one report contains confirmed and indeterminate
groups. `:raise` gives the indeterminate result precedence and uses
`NOne.ObservationError`.

## SQL normalization

NOne uses a small lexical scanner, not a full SQL parser. It normalizes common
numeric and single-quoted literals, PostgreSQL positional placeholders, and
PostgreSQL dollar-quoted literals. It collapses whitespace only outside quoted
text. It preserves double-quoted, backtick-quoted, and bracket-quoted
identifiers, and it recognizes line and block comments without normalizing
their contents. Line-comment endings remain in the fingerprint.

Malformed quoted text, nested block comments, unsupported dollar-quote tags,
or PostgreSQL escape strings keep their complete original identity. Normalized
and original fallback identities remain separate
inside NOne. Vendor-specific SQL syntax outside these limits can produce
separate fingerprints.

## ExUnit

Use the ExUnit helper for focused regression tests:

```elixir
import NOne.ExUnit

assert_no_repeated_queries "reviews.index", max_occurrences: 1 do
  Reviews.list_reviews(workspace)
end
```

The ExUnit helper defaults to `max_occurrences: 1` and
`min_parameter_variants: 1`.

## Development

Run the package checks with Mix:

```bash
mix check
```

Run the opt-in PostgreSQL integration tests with a connection URL for an
existing test database:

```bash
N_ONE_POSTGRES_URL='postgresql://user@host/database' mix test.postgres
```

These tests use the real Ecto PostgreSQL adapter and only execute read-only
transactions with `SELECT` and `VALUES` statements. The command fails when
`N_ONE_POSTGRES_URL` is missing or the database is unavailable. The normal
`mix check` command does not require this variable or a PostgreSQL server.
