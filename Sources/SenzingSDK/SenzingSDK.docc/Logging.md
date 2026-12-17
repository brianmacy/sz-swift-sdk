# Logging

Receive the engine's native log messages in Swift, or redirect its default
output.

## Overview

``SzLogging`` wraps the runtime's `libSzLogging` C API. Its names follow the
Senzing C++ and Rust SDKs in the C# style. It is a static interface: logging is
process-global native state with one implementation, so there is no logging
object to create, keep alive or destroy, and no environment is needed. The
only lifetimes are the environment's and each registration's, and neither has
to outlive the other. The environment uses whatever logging is configured.

```swift
// Register before the first getEngine() to capture the runtime's setup
// messages, then silence stderr.
let registration = try SzLogging.registerCallback(minLevel: .info) { record in
    print("[\(record.level)] \(record.module): \(record.message)")
}
try SzLogging.setDefaultOutput(.null)

let environment = try SzCoreEnvironment(instanceName: "my-app", settings: settings)
let engine = try environment.getEngine()
// ... use the engine; every SzLogging call is safe at any time ...

environment.destroy()
registration.unregister()  // before or after destroy(): either order works
try SzLogging.setDefaultOutput(.stderr)
```

### When to change logging

Every logging call is safe at any time, from any thread: before any
environment exists, while one is initialized and other threads are logging,
after it is destroyed, and from inside a log callback.

### Callbacks

A callback receives an ``SzLogRecord``: the ``SzLogLevel``, the native module
and thread hash, the message in the registration's ``SzLogFormat``
(``SzLogFormat/bare`` unless the options say otherwise), the UTC timestamp,
the OS thread id, and the session the message was logged for (`nil` for a
process-level message). Native may call it concurrently from many threads, so
keep it fast and thread-safe, and never call the engine from it, or destroy
the environment.

``SzLogging/registerCallback(_:_:)`` hears every thread;
``SzLogging/registerThreadLocalCallback(_:_:)`` hears only the calling OS
thread (unregister it before that thread exits), and
``SzLogging/captureThreadLogs(_:)`` collects that thread's records until
``SzLogCapture/finish()``. ``SzLogRegistration/setLevel(_:)`` changes one
registration's level in place. Registering a callback lowers the native level
to its minimum level if needed, and the native level stays there while the
callback is registered.

Native owns the end of every callback's life and releases the closure (and
what it captured) exactly once, after the registration is removed and no
invocation of it is in flight. A registration unregisters when it is
released or on ``SzLogRegistration/unregister()``: outside any callback the
closure is gone when that returns; inside a callback (its own or another's)
delivery stops at once and native releases the closure when the last
invocation in flight returns. ``SzLogRegistration/leak()`` keeps a callback
for the process lifetime.

### The default sink

``SzLogging/setDefaultOutput(_:)`` sends the default sink to stderr, stdout, a
file (``SzLogOutput/file(_:)`` truncates, ``SzLogOutput/appendFile(_:)``
appends) or nowhere; ``SzLogging/setDefaultCallback(_:_:)`` makes a callback
the default sink, at its level and format in one call, and native releases a
replaced default callback. ``SzLogging/getDefaultOutput()``,
``SzLogging/getDefaultFormat()`` and ``SzLogging/getDefaultLogLevel()`` read
the default sink back. Changing the output keeps the default level and
format. Native creates a file with its parent directories, refuses one it
cannot open (``SzErrorKind/badInput``, keeping the previous output), and
flushes it when the output is replaced, when the environment is destroyed,
and at process exit.

### Verbose logging

``SzLogging`` alone decides what native logs: the environment has no verbose
switch. Register a callback at ``SzLogLevel/trace``, or lower the default
level with ``SzLogging/setDefaultLogLevel(_:)``, before the first `get...`
call to receive the runtime setup, starting with an `SzEnvironment_init(...)`
message. Without either, native logs errors only.

## Topics

### Controls

- ``SzLogging``
- ``SzLogRegistration``
- ``SzLogCapture``

### Values

- ``SzLogLevel``
- ``SzLogFormat``
- ``SzLogOutput``
- ``SzLogOutputType``
- ``SzLogCallbackOptions``
- ``SzLogRecord``
- ``SzLogCallback``
