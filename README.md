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
  max_occurrences: 3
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
of the same fingerprint. Use `NOne.collect/3` when you want the report instead
of automatic enforcement.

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
  commands: [:select],
  ignore_sources: ["schema_migrations"],
  ignore_queries: [~r/health_check/]
) do
  Reviews.list_reviews(workspace)
end
```

Ignored queries still contribute to `report.query_count`; filtering controls
findings, not the observed total.

## ExUnit

Use the ExUnit helper for focused regression tests:

```elixir
import NOne.ExUnit

assert_no_repeated_queries "reviews.index", max_occurrences: 1 do
  Reviews.list_reviews(workspace)
end
```

## Development

Run the package checks with Mix:

```bash
mix check
```
