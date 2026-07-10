# Changelog

All notable changes to this project will be documented in this file.

## [Unreleased]

## [0.2.0] - 2026-07-10

### Changed

- Replace per-operation Telemetry handlers and collector processes with one
  application-owned handler and synchronous operation-owned ETS storage.
- Make logical operation participation explicit across process boundaries with
  `NOne.capture_context/0` and `NOne.with_context/2`.
- Rename `max_repeats` to `max_occurrences` and replace polymorphic filtering
  with explicit command, source, and query options.
- Replace the response-callback Plug adapter with Phoenix router-dispatch
  lifecycle instrumentation that closes on success and exception events.
- Fail closed when query observation cannot produce a reliable report.

### Removed

- Remove the public `start/2`, `finish/1`, and `cancel/1` lifecycle API.
- Remove `NOne.Plug` and the per-operation `telemetry_events` option.

## [0.1.0] - 2026-07-10

### Added

- Repeated Ecto query fingerprint detection at operation boundaries.
- Phoenix Plug and ExUnit integrations for request and test boundaries.
