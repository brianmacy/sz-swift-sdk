# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- iOS builds against a Senzing `Sz.xcframework` you provide, linked into a
  local checkout with `tools/link-ios-framework.sh`.

### Changed

- **Logging is independent of the environment (breaking).** `SzLogging` is
  now a static interface (a caseless `public enum SzLogging` with `static`
  functions) instead of a protocol reached through
  `SzEnvironment.getLogging()`: logging is process-global native state with
  one implementation (`libSzLogging`), so there is no logging object to
  create, keep alive or destroy. The environment uses whatever logging is
  configured. Removed with no shim: `SzEnvironment.getLogging()`, the
  `SzLogging` protocol, and `SzCoreLogging` with `getInstance()`. Method names
  are unchanged; `SzLogRegistration` still unregisters when released. The
  Senzing 4.5 usage rule is unchanged: register, unregister and change sinks
  only before the first subsystem is initialized or after the environment is
  destroyed. Migration: `environment.getLogging().setDefaultLogLevel(.debug)`
  becomes `SzLogging.setDefaultLogLevel(.debug)`, and
  `logging.registerCallback(...)` becomes `SzLogging.registerCallback(...)`.
- `SzAsyncEngine.processRedoRecords()` returns an `SzRedoReport` instead of a
  count (breaking). A redo record that fails no longer stops the drain or is
  lost: it is listed in `failed` with its error, for retry.
- `SzCoreEnvironment.getActiveInstance()` called while `destroy()` is running
  waits for it to finish and returns `nil`, instead of returning the
  environment being destroyed.

### Fixed

- **Logging: a callback native can still call is never freed.** Unregistering
  (or releasing) an `SzLogRegistration` used to free the callback's native
  `user_data` right after `SzLogging_unregisterCallback`, which on Senzing
  4.5 returns without waiting for callbacks running on other threads and
  removes nothing once process exit has begun, so a thread still logging could
  call freed memory. The object native holds is now permanent (a few dozen
  bytes per callback, intentionally leaked); the callback and its captures are
  released exactly once, when the registration is inactive and no call to it
  is running. A replaced default callback is likewise released once idle,
  instead of being kept for the process. Captures may be released on a native
  logging thread as the last running call returns; their `deinit` then runs
  as inside a log callback, so it cannot unregister natively mid-iteration.
- **Logging: native sink calls are serialized.** Native 4.5 locks its sink
  list only to add or remove a registration: `setDefaultCallback` and
  `setDefaultOutput` replace the default sink, and `setDefaultFormatter` its
  formatter, without that lock, so two threads calling, say,
  `registerCallback` and `setDefaultCallback` raced inside native. Every SDK
  call that touches the sink list or the level (`setLogLevel` reads the list)
  now runs under one process-wide lock, which a callback native runs on the
  locking thread can re-enter with `setDefaultLogLevel(_:)`.
- **Logging: a log file native cannot open throws before anything changes.**
  `setDefaultOutput(.file(_:))` checked the file in append mode, but native
  opens it with truncation; a file that allows only appending passed the
  check, native then kept its old output, and the SDK had already retired a
  default callback, so default logging was silently lost. The check now opens
  the file as native does and throws `.badInput`, keeping the default sink.

### Documentation

- The Senzing 4.5 logging rule is stated precisely: "first initialization"
  is the first call that initializes any subsystem (`getEngine()`,
  `getDiagnostic()`, `getConfigManager()`, `getProduct()`,
  `getActiveConfigID()`); breaking the rule is undefined behavior inside
  native, which the SDK cannot make safe; the level calls are safe while
  logging threads run; a registration released inside a callback stays
  registered natively, inactive, still formatted for and still lowering the
  effective level.
- Logging callbacks: never call `SzLogging` while holding a lock the callback
  also takes (native may log synchronously during the call on a failure
  path). On Senzing 4.5, a default callback should use the bare, legacy or
  JSONL format when more than one thread logs: native's default format races
  in the unsynchronized default callback sink.
- Install steps add `brew trust` for the Senzing tap; the quick start reads the
  engine settings from `SENZING_ENGINE_CONFIGURATION_JSON` instead of
  hard-coding paths; examples use ISO 8601 dates; the default flags are noted
  as a starting point, not production settings.
- The concurrency guide states only what the SDK guarantees about call order,
  not engine behavior under concurrent writes.

## [0.1.0] - 2026-11-23

First release. Requires Senzing 4.5 or later, installed separately.

### Added

- Version-pinned SwiftPM dependency (`from: "0.1.0"`): the package finds the
  runtime's C headers and `libSz` through pkg-config (`senzing.pc`, written by
  `tools/senzing-pkgconfig.sh`), with no unsafe build flags in the `SenzingSDK`
  product. Apps bundle `libSz` or add an rpath to the runtime's `lib`
  directory; on Linux, `LD_LIBRARY_PATH` also works.
- SwiftPM package `SenzingSDK` over the Senzing V4 C API of an installed
  runtime (Senzing 4.5 or later): a `CSenzing` module map over the runtime's C
  headers; nothing from the runtime is vendored.
- The C# SDK object model: `SzEnvironment`/`SzCoreEnvironment` (initializer and
  builder; one active environment per process), `SzEngine`, `SzConfigManager`,
  `SzConfig`, `SzDiagnostic`, `SzProduct`, as protocols with native-backed
  `SzCore*` classes. Every C# method is present; each `flags` argument defaults
  to the method's `...DefaultFlags`.
- `SzFlags` (`OptionSet`) and `SzFlagUsageGroup`, generated from `szflags.json`.
- `SzError` with `SzErrorKind`: the C# exception hierarchy, with the native
  error-code table generated from `szerrors.json`; typed throws everywhere;
  `catch SzError.badInput`-style patterns that honor the hierarchy.
- `Codable` models for the common responses (`SzEntityResponse`,
  `SzSearchResponse`, `SzWhyResponse`, `SzWithInfoResponse`, `SzVersionInfo`,
  `SzLicenseInfo`, `SzConfigRegistry`, `SzDataSourceRegistry`), `as:` variants
  of the common calls, and `addRecord` for any `Encodable` record.
- `SzInternalID` for `INTERNAL_ID` / `INTERNAL_ID_2` in the models: decodes the
  integer or the string form the engine reports, and encodes it back as read.
- `SzLogging` over the `libSzLogging.h` C API, following the Senzing C++ and
  Rust SDKs: `environment.getLogging()` / `SzCoreLogging.getInstance()`,
  process-wide callbacks (`registerCallback`, released or `unregister()`ed
  registrations, `leak()`), the default callback, output (stderr, stdout,
  file, null), format and level, and `getEffectiveLogLevel()`. Example
  `example_logging`.
- `SzAsyncEngine`: an `async` counterpart of every `SzEngine` method,
  generated from the `SzEngine` declarations (`tools/generate-async-engine.swift`,
  drift-checked in CI), run on a fixed pool of long-lived worker threads
  (`maxConcurrentCalls`, default: processor count capped at 4). Calls
  cancelled before they start throw `CancellationError`; started calls run to
  completion. `destroy()` fails queued calls and joins the workers before
  native teardown. Measured on Senzing 4.5.0 (macOS, Apple silicon, 4 bursts
  of 400 `getEntity` calls 8 s apart, 8 concurrent calls): a GCD-queue design
  touched 32 distinct OS threads, and the first call on each new thread took
  a median 9.1 ms against 1.0 ms warm; the worker pool used exactly 8 threads, paid the
  cold first call 8 times instead of 32, and ran warm calls at a median 0.95 ms.
- SDK calls made from inside an SDK call on the same thread (from a log
  callback) throw instead of deadlocking behind a waiting `destroy()`;
  `destroy()` from there takes effect when the running call returns.
- `tools/generate-sdk-tables.swift`: regenerates the flag and error tables
  from an installed runtime.
- Swift Testing suite against the real engine (no mocks), an isolated SQLite
  repository per test, the Senzing demo truth set; 100% line coverage of the
  `SenzingSDK` module.
- Examples: `example_load_truthset`, `example_search`, `example_why`,
  `example_async_engine`.
- DocC documentation published to GitHub Pages; CI on macOS and Linux;
  swift-format lint; CodeQL and dependency review.

[Unreleased]: https://github.com/brianmacy/sz-swift-sdk/compare/0.1.0...HEAD
[0.1.0]: https://github.com/brianmacy/sz-swift-sdk/releases/tag/0.1.0
