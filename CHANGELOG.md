# Changelog

All notable changes to this project will be documented in this file.

## [Unreleased]

### Removed

- Remove the misleading `commands` filter and `NOne.Finding.command` field;
  source and exact/regex query filters remain available.

### Changed

- Make `NOne.ExUnit.assert_no_repeated_queries/2` allow only one occurrence by
  default while preserving explicit `max_occurrences` overrides.

### Fixed

- Detach query instrumentation when the application stops and fail closed when
  instrumentation disappears or restarts during an operation.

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
