# Logging

Receive the engine's native log messages in Swift, or redirect its default
output.

## Overview

``SzLogging`` wraps the runtime's `libSzLogging` C API. Its names follow the
Senzing C++ and Rust SDKs in the C# style. It is a static interface: logging
is process-global native state with one implementation, so there is no logging
object to create, keep alive or destroy, and no environment is needed. The
environment uses whatever logging is configured.

```swift
// Before any subsystem is initialized: register, then silence stderr.
let registration = try SzLogging.registerCallback(minLevel: .info) { record in
    print("[\(record.level)] \(record.module): \(record.message)")
}
try SzLogging.setDefaultOutput(.null)

let environment = try SzCoreEnvironment(instanceName: "my-app", settings: settings)
let engine = try environment.getEngine()
// ... use the engine; setDefaultLogLevel(_:) is safe at any time ...

environment.destroy()
registration.unregister()  // after destroy(), not while the engine runs
try SzLogging.setDefaultOutput(.stderr)
```

### When to change logging

Native rebuilds its sink list without locking it against threads that are
logging. Register and unregister callbacks (releasing an
``SzLogRegistration`` unregisters it), and change the default callback, output
or format, only before the first subsystem is initialized or after the
environment is destroyed. The first initialization is the first call that
initializes any subsystem: ``SzEnvironment/getEngine()``,
``SzEnvironment/getDiagnostic()``, ``SzEnvironment/getConfigManager()``,
``SzEnvironment/getProduct()``, or ``SzEnvironment/getActiveConfigID()``
(which initializes the engine).

Breaking this rule is undefined behavior inside native. The SDK keeps its own
memory valid, never freeing anything native can still call, but it cannot
make native safe.

``SzLogging/setDefaultLogLevel(_:)`` and ``SzLogging/getEffectiveLogLevel()``
are safe at any time, while logging threads run. The SDK serializes its native
logging calls under one process-wide lock, so a level change never races
another SDK logging call.

### Callbacks

A callback receives an ``SzLogRecord``: the ``SzLogLevel``, the native module
and thread hash, and the message in the registration's ``SzLogFormat``
(``SzLogFormat/bare`` unless the options say otherwise). Native may call it
concurrently from many threads, so keep it fast and thread-safe, and never
call the engine from it. From inside a callback, calls that change sinks throw
``SzErrorKind/configuration``; ``SzLogging/setDefaultLogLevel(_:)`` is allowed.

Never call ``SzLogging`` while holding a lock your callback also takes. On a
native failure path, native logs on the calling thread during the
``SzLogging`` call, so the callback would wait for the lock that thread
already holds: a deadlock.

A registration unregisters when it is released; ``SzLogRegistration/leak()``
keeps it for the process lifetime. Registering a callback lowers the native
level to its minimum level if needed, and the native level stays there while
the callback is registered.

Once a registration is unregistered, or a default callback replaced, the
callback and what it captures are released as soon as no call to it is
running: possibly on a native logging thread, as the last running call
returns. Released there, a capture's `deinit` runs as if inside a callback
(sink changes throw, and unregistration skips native). Unregistered or released inside a callback, a registration stops
delivery at once, but native cannot unregister it there: it stays registered
natively, inactive, for the process. Native still formats each message for
it, and it keeps the effective level lowered to its minimum level.

### Memory native holds

Native never reports when it is done with a callback's `user_data`, and at
process exit it ignores unregistration, so native can still call through a
`user_data` after its registration is released (for example, from a thread
still logging when `main` returns); the SDK drops such messages. The small
object native holds for each callback is therefore intentionally never freed;
only the callback and its captures are released.

### The default sink

``SzLogging/setDefaultOutput(_:)`` sends the default sink to stderr, stdout, a
file or nowhere; ``SzLogging/setDefaultCallback(_:_:)`` makes a callback the
default sink. Changing the output resets the default format to
``SzLogFormat/legacy``, so call ``SzLogging/setDefaultFormat(_:)`` afterwards.
A file is created with its parent directories, truncated when opened, and
flushed when the output is replaced and at process exit. The SDK opens a file
as native will (write, create, truncate) before changing anything, so a file
native could not open throws ``SzErrorKind/badInput`` and the default sink is
kept.

On Senzing 4.5, give a default callback the ``SzLogFormat/bare``,
``SzLogFormat/legacy`` or ``SzLogFormat/jsonl`` format when more than one
thread logs: native serializes nothing in the default callback's sink, and its
``SzLogFormat/default`` formatter rewrites a cached timestamp for every
message, so concurrent messages race inside native. Registered callbacks and
the stderr, stdout, file and null outputs are unaffected.

### Verbose logging

`verboseLogging: true` on ``SzCoreEnvironment`` makes the subsystems log their
calls at ``SzLogLevel/trace``; a callback registered at that level receives
them.

### Not wrapped

`SzLogging_registerThreadLocalCallback` is not wrapped: the Senzing 4.5 runtime
accepts such a registration but delivers no messages to it.

## Topics

### Controls

- ``SzLogging``
- ``SzLogRegistration``

### Values

- ``SzLogLevel``
- ``SzLogFormat``
- ``SzLogOutput``
- ``SzLogOutputType``
- ``SzLogCallbackOptions``
- ``SzLogRecord``
- ``SzLogCallback``
