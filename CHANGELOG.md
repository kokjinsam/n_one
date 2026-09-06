# Changelog

## Unreleased

- Rename the application and public namespace to EctoEcho without compatibility wrappers.
- Replace enforcement with non-fatal operation diagnostics and structured completion, abort, and diagnostic-failure events.
- Detect repeated equivalent SQL from occurrence count alone.
- Add stable finding IDs, approximate parameter evidence, bounded sanitized callsite distributions, and reasoned suppressions.
- Add a Phoenix route boundary, an ExUnit suite formatter, and the required test-attribution hook.
- Add a complete root `.tool-versions`; Mix aliases remain the public command interface for this small library.
- Require Elixir 1.20 or later.

The entries below describe historical releases under the former package name.

All notable changes to this project will be documented in this file.

## [Unreleased]

### Added

- Add `min_parameter_variants`, with an application and operation default of
  `1`, to filter repeated groups by approximate parameter variation.
- Add Repo identity, parameter pattern, sample application call site,
  accumulated Ecto query time, and timed-occurrence count to findings.
- Return parameter-metadata uncertainty as explicit `indeterminate` report
  groups. ExUnit fails on these groups, and `watch/3` applies its configured
  action with a distinct observation error.

### Removed

- Remove the misleading `commands` filter and `NOne.Finding.command` field;
  source and exact/regex query filters remain available.

### Changed

- Make `NOne.ExUnit.assert_no_repeated_queries/2` allow only one occurrence by
  default while preserving explicit occurrence and parameter overrides.
- Group query fingerprints by metadata Repo identity and Ecto source.
- Replace regular-expression SQL rewriting with a lexical scanner that
  preserves quoted identifiers and comments, handles PostgreSQL dollar-quoted
  literals, and keeps malformed input as a separate original identity.
- Consolidate process-local operation storage and lifecycle handling in
  `NOne.Operation`.

### Fixed

- Detach query instrumentation when the application stops and fail closed when
  instrumentation disappears or restarts during an operation.
- Keep argument values out of retained sample call sites.
- Preserve Unicode and dollar-sign identifiers and line-comment boundaries in
  query fingerprints. Use complete original identity for nested block comments,
  unsupported dollar-quote tags, and PostgreSQL escape strings.
- Report confirmed and indeterminate groups together in log and Telemetry modes
  while preserving observation-error precedence in raise mode.

## [0.2.0] - 2026-07-10

### Changed

- Replace per-operation Telemetry handlers and collector processes with one
  application-owned handler and process-local operation state.
- Keep operation boundaries process-local so concurrent processes remain
  isolated without shared storage or propagation APIs.
- Rename `max_repeats` to `max_occurrences` and replace polymorphic filtering
  with explicit command, source, and query options.
- Make `:raise` the default violation action while retaining explicit `:log`,
  `:telemetry`, and `:off` alternatives.
- Replace `NOne.Plug` with the composable `NOne.Phoenix` endpoint plug. It
  finishes before sending a response and uses only the Phoenix router exception
  event to cancel failed requests before error rendering.
- Raise immediately when a manual boundary starts without query
  instrumentation.

### Removed

- Remove the public `start/2`, `finish/1`, and `cancel/1` lifecycle API.
- Remove `NOne.Plug`, nested Phoenix configuration, and the per-operation
  `telemetry_events` option.

## [0.1.0] - 2026-07-10

### Added

- Repeated Ecto query fingerprint detection at operation boundaries.
- Phoenix Plug and ExUnit integrations for request and test boundaries.
