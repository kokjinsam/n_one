# NOne

Detect repeated Ecto query fingerprints across explicit operation contexts.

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
  on_violation: :log,
  max_occurrences: 3
```

NOne installs one query handler for each configured Repo event. Individual
operations do not attach global Telemetry handlers.

When `enabled: false`, `watch/3` is an inert boundary that only runs the wrapped
function. `collect/3` remains a fail-closed assertion API and raises
`NOne.ObservationError` when instrumentation is unavailable.

## Operation boundaries

```elixir
NOne.watch("reviews.index", [max_occurrences: 1], fn ->
  Reviews.list_reviews(workspace)
end)
```

`max_occurrences: 1` allows the first query and reports the second occurrence
of the same fingerprint. Use `NOne.collect/3` when you want the report instead
of automatic enforcement.

Queries from another process are isolated unless it explicitly joins the
operation:

```elixir
context = NOne.capture_context()

Task.async(fn ->
  NOne.with_context(context, fn ->
    Reviews.load_details()
  end)
end)
|> Task.await()
```

Only concurrency boundaries need context propagation; query functions remain
unchanged. Nested operations both observe queries emitted by the inner
operation.

## Phoenix

Use Phoenix router-dispatch lifecycle events as request-operation boundaries:

```elixir
config :n_one,
  phoenix: [on_violation: :log, max_occurrences: 3]
```

Router dispatches close on both `:stop` and `:exception`. The Phoenix adapter
supports `:log`, `:telemetry`, and `:off`; use an explicit `NOne.watch/3` or the
ExUnit helper when violations must raise.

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
