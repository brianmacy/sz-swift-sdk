# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Changed (breaking: Senzing v5 session C API)

- **Logging uses the v5 Ex API with native release.** Every registration is
  `SzLogging_registerCallbackEx`, and `setDefaultCallback` is
  `SzLogging_setDefaultCallbackEx` (level and format in one call), each with
  a release hook: native releases the closure exactly once, after the
  registration is removed and no invocation is in flight. A callback
  unregistered from inside a callback, or a replaced default callback, is no
  longer leaked, and every `SzLogging` call is allowed from inside a callback
  (the `.configuration` error there is gone).
  - Added: `registerThreadLocalCallback(_:_:)`, `captureThreadLogs(_:)` and
    `SzLogCapture`; `SzLogRegistration.setLevel(_:)` / `getLevel()`;
    `getDefaultOutput()`, `getDefaultFormat()`, `getDefaultLogLevel()`;
    `SzLogOutput.appendFile(_:)` and `.callback`, and `SzLogOutputType`
    `.callback` / `.fileAppend`; `SzLogRecord.timestampNs`, `timestamp`,
    `threadID` and `session` (the session a message was logged for).
  - `SzLogCapture.finish()` unregisters and takes the buffer as one step, under
    the capture's own lock: two concurrent calls could split the records (the
    second returned a partial buffer while the first waited for an in-flight
    invocation). Concurrent and later calls now return an empty array.
  - Breaking: `setDefaultLogLevel(_:)` and `getEffectiveLogLevel()` now
    throw (`.unrecoverable` during process exit; native returns a status), and
    `SzLogRegistration` has two new requirements. `setDefaultOutput(_:)` no
    longer opens a file itself: native creates it and returns -2 for one it
    cannot open (`.badInput`, the previous output kept). Status returns other
    than -1, -2, -3 throw `.general`.

- **Logging is independent of the environment.** `SzLogging` is now a static
  interface (a caseless `public enum SzLogging` with `static` functions)
  instead of a protocol reached through `SzEnvironment.getLogging()`: logging
  is process-global native state with one implementation (`libSzLogging`), so
  there is no logging object to create, keep alive or destroy, and no
  lifetime or ordering requirement between logging, registrations and the
  environment. The environment uses whatever logging is configured. Removed
  with no shim: `SzEnvironment.getLogging()`, the `SzLogging` protocol, and
  `SzCoreLogging` with `getInstance()`. Method names are unchanged;
  `SzLogRegistration` still unregisters when released. Migration:
  `environment.getLogging().setDefaultLogLevel(.debug)` becomes
  `SzLogging.setDefaultLogLevel(.debug)`, and `logging.registerCallback(...)`
  becomes `SzLogging.registerCallback(...)`.

- **No verbose flag.** `SzEnvironment_init` no longer takes a verbose
  argument, so the SDK drops it with no shim: `SzCoreEnvironment`'s
  `verboseLogging` initializer parameter and property and
  `Builder.verboseLogging(_:)` are removed. `SzLogging` alone decides what
  native logs (errors only unless the application configures it): register a
  callback at `.trace`, or lower the default level, before the first `get...`
  call.

- **Requires Senzing v5.** The SDK binds the v5 session-handle C API
  (`libSzEnvironment.h`, `libSzSession.h`, `libSzEngine.h`,
  `libSzConfigManager.h`, and the v5 forms of `SzConfig_*`, `SzDiagnostic_*`,
  `SzProduct_*`) instead of the deleted v4 API (`libSz.h`, `libSzConfigMgr.h`,
  the per-subsystem init/destroy functions).
- **One session per environment.** `SzCoreEnvironment` keeps its initializer,
  builder and accessors. The first `get...` accessor initializes the process
  runtime (`SzEnvironment_init`); the first engine, config-manager or
  diagnostic accessor, or `getActiveConfigID()`, opens the environment's one
  session (`SzSession_open`, or `SzSession_openWithConfigID` with a
  `configID`), named after `instanceName`. Every engine, config-manager and
  diagnostic call runs on that session. `reinitialize(configID:)` is
  `SzSession_reinit`; `getActiveConfigID()` is `SzSession_getActiveConfigID`;
  `destroy()` closes the session, then `SzEnvironment_destroy`.
- **Settings.** `settings` is still one document. The SDK splits it by group:
  the session groups (`SQL`, `HYBRID`, `DATA_ENCRYPTION`, `ER`, `LDR`, `STORE`
  and the cluster groups `HYBRID` or `SQL.DEFAULT_HYBRID_CLUSTER` names) open
  the session, every other group (`PIPELINE`, ...) initializes the runtime.
  The runtime groups are fixed for the life of the process: an environment
  with other runtime groups than the first one fails with SENZ9814.
- **Errors.** Every native error is read from the one thread-local v5 last
  exception (`SzEnvironment_getLastException`). Its kind comes from the
  runtime's category API (`libSzError.h`): `SzError_getCategory(code)` names
  the category, which maps to the `SzErrorKind` of the same name; an unknown
  name walks the `SzError_getCategories()` parents to the nearest known kind.
  The generated `SzErrorCodes.swift` table and its `szerrors.json` input are
  gone; `tools/generate-sdk-tables.swift` now generates only the flags.
- **Session error kinds:** `sessionClosed` (9818) and `closeInCall` (9820)
  under `general`; `sessionCapReached` (9819), `destroyIncomplete` (9832) and
  `closeTimedOut` (9833) under `retryable`; `sessionFaulted` (9824) under
  `unrecoverable`, with matching `catch SzError.<kind>` patterns.
- **`SzDiagnostic.purgeRepository(expectedRepositoryID:)`** replaces
  `purgeRepository()`: pass the `repositoryId` from `getRepositoryInfo()`;
  another ID is refused (SENZ9825) before anything is deleted.
- **`SzExportHandle.rawValue`** is `UInt64` (the v5 `SzExportHandle`).
- **`SzFlags.withInfo`** is passed to the engine (v5 builds the info
  document only when it is set) instead of being an SDK-only bit.
- **Models.** `SzEntityFeature` and `SzFeatureValue` decode v5's
  `LIB_FEAT_REF` (an integer or an opaque string token) as
  `libraryFeatureRef: SzInternalID?`, replacing `libraryFeatureID`
  (`LIB_FEAT_ID`).
- **Product.** `getVersion()` / `getLicense()` use the v5 result buffers
  (freed by the SDK) and need only the runtime, not a session.
- **Logging** on the v5 `libSzLogging.h`: `setDefaultOutput(_:)` and
  `setDefaultFormat(_:)` throw when native returns a non-zero status. Changing
  the output keeps the default format (v5), and the 4.5 rule to change sinks
  only while no engine is initialized is gone.
- The C module is imported `internal`, so the v5 C `SzLogRecord` type never
  clashes with the SDK's `SzLogRecord` in client code.
- Tooling: `tools/senzing-pkgconfig.sh` and the test support detect a runtime
  by `libSzEnvironment.h`; the test support also finds `data` inside the
  runtime directory (a build distribution's layout).
- iOS: the package still links a `Sz.xcframework` you provide, which must now
  be a v5 build.
- CI installs a released 4.x runtime, so the v5 build and tests cannot pass
  there until a v5 runtime is installable.

### Added

- Tests: `SENZING_TEST_CONNECTION`, a connection template (`{path}` = the
  repository file), runs the suite on a store that creates its own schema;
  assertions about SQLite's own behavior run only on SQLite.
- `tools/senzing-pkgconfig.sh` accepts a runtime without
  `szBuildVersion.json` (Version 0).

- iOS builds against a Senzing `Sz.xcframework` you provide, linked into a
  local checkout with `tools/link-ios-framework.sh`.

### Changed

- `SzAsyncEngine.processRedoRecords()` returns an `SzRedoReport` instead of a
  count (breaking). A redo record that fails no longer stops the drain or is
  lost: it is listed in `failed` with its error, for retry.
- `SzCoreEnvironment.getActiveInstance()` called while `destroy()` is running
  waits for it to finish and returns `nil`, instead of returning the
  environment being destroyed.

### Documentation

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
