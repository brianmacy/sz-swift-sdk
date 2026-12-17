# CLAUDE.md

Guidance for Claude Code when working in this repository.

## What this is

`sz-swift-sdk` is an unofficial Swift SDK for Senzing (v5 session C API on this branch). It follows the C#
SDK's object model (as `sz-cpp-sdk` and `sz-rust-sdk` do) with Swift naming
and Swift 6 types. [docs/api-mapping.md](docs/api-mapping.md) is the C# to
Swift contract. The repository is public: no internal details, unreleased
Senzing features, or private build information.

## Layout

| Path | Contents |
|---|---|
| `Package.swift` | `CSenzing` finds the runtime through pkg-config (`senzing.pc`, from `tools/senzing-pkgconfig.sh`): no unsafe flags in the `SenzingSDK` product. Tests and examples alone add an rpath (unsafe flags) to `libSz`. |
| `Sources/CSenzing` | Module map + umbrella header over the runtime's C headers (nothing vendored). |
| `Sources/SenzingSDK/*.swift` | Public protocols (`SzEnvironment`, `SzEngine`, ...), `SzError`, `SzFlags`, defaults, typed and async APIs. |
| `Sources/SenzingSDK/Core` | `SzCore*` classes over the C API; `SzLogging+Core.swift`, `SzLogging`'s static functions. |
| `Sources/SenzingSDK/Internal` | Native call helpers, locks, JSON helpers. |
| `Sources/SenzingSDK/Generated` | Flag constants from `szflags.json`, and `SzAsyncEngine`'s mirror. Do not edit. |
| `Sources/SenzingSDK/Models` | `Codable` response models. |
| `Sources/SenzingSDK/SenzingSDK.docc` | DocC catalog. |
| `Tests/SenzingTestSupport` | Repository provisioning, truth-set data (shared with examples). |
| `Tests/SenzingSDKTests` | Swift Testing suites. |
| `Examples/` | `example_*` executables. |
| `tools/generate-sdk-tables.swift` | Code generator: flag constants and usage groups. |
| `tools/generate-async-engine.swift` | Code generator: `SzAsyncEngine`'s async mirror of `SzEngine`. Rerun after any `SzEngine` change. |

## Commands

```bash
swift build
swift test                                   # real engine; needs sqlite3
swift test --enable-code-coverage
swift format lint --strict --recursive Package.swift Sources Tests Examples tools
swift format format --in-place --recursive Package.swift Sources Tests Examples tools
swift tools/generate-sdk-tables.swift        # regenerate from the installed runtime
swift tools/generate-async-engine.swift      # regenerate SzAsyncEngine's async mirror
tools/tsan.sh                                # ThreadSanitizer, macOS, local only
swift run example_load_truthset
```

Run `tools/senzing-pkgconfig.sh [er-dir] [out-dir]` once per runtime (writes `senzing.pc`; with an
out-dir, point `PKG_CONFIG_PATH` at it). A v5 build distribution works as the er-dir. Set `SENZING_DIR` so the test support finds the same runtime's resources.
Never add unsafe flags to `CSenzing` or `SenzingSDK`: they would break version-pinned dependencies.

## Rules

- **Ground every C call in the installed headers** (`<runtime>/er/sdk/c/*.h`,
  `szhelpers/SzLang_helpers.h`), never memory. The v5 session API: free every
  `SzStringResult` response with `SzHelper_free` (`Native.take`). Export
  handles are released with `SzEngine_closeExportReport`.
- **Error kinds come from the runtime** (`libSzError.h`, `ErrorCategories`):
  category name -> `SzErrorKind` by name, walking parents for an unknown
  name. Never add a code table or a copy of `szerrors.json`.
- **Read native errors on the calling thread**, immediately after the call:
  the one v5 last exception (`SzEnvironment_getLastException`) is per thread.
- **Settings**: `SettingsTiers` splits the one settings document into the
  runtime groups (`SzEnvironment_init`, fixed for the process: SENZ9814) and
  the session groups (`SzSession_open`). Tests use one runtime per process.
- **Every native call runs inside `EnvironmentState.execute`** (shared lock);
  `destroy()` takes the lock exclusively. Never nest `execute`.
- **`SzAsyncEngine` runs calls on its own pthread workers**, never GCD or the
  cooperative pool: the engine keeps working state per OS thread. Its methods
  are generated; edit `SzEngine`, then run `swift tools/generate-async-engine.swift`.
- **`SzLogging` is the exception**: a static interface (caseless `enum`),
  process-wide, outside any environment's lock and lifetime; no environment
  accessor. Only the v5 Ex API (`SzLogging_registerCallbackEx`,
  `setDefaultCallbackEx`): each registration's slot is native `user_data`,
  retained once for native and released by native through the release hook,
  so every call is allowed inside a callback and the SDK keeps no per-thread
  state. Logging tests restore stderr/legacy/ERROR.
- **Typed throws everywhere**: `throws(SzError)`. Closures passed to typed APIs
  need an explicit `throws(SzError)` annotation.
- **Protocol defaults** live in `SzEngine+Defaults.swift` as same-signature
  extension methods with default arguments; conforming types must implement
  every requirement.
- **No mocks.** Tests use the real engine (see TEST_STANDARDS.md). Assertions
  about engine behavior come from observed output.
- **100% line coverage** of `SenzingSDK`; swift-format lint clean.
- **Generated files** change only through the generator; CI fails on drift.
- **No AI attribution** in commits, PR bodies or files. Commits are GPG-signed.
- Docs: README, CHANGELOG (Keep a Changelog), DocC articles, and
  `docs/api-mapping.md` change with the API.
