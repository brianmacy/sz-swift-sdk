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
// ... use the engine; setDefaultLogLevel(_:) is safe at any time ...

environment.destroy()
registration.unregister()  // before or after destroy(): either order works
try SzLogging.setDefaultOutput(.stderr)
```

### When to change logging

Every logging call is safe at any time, from any thread: before any
environment exists, while one is initialized and other threads are logging,
and after it is destroyed.

### Callbacks

A callback receives an ``SzLogRecord``: the ``SzLogLevel``, the native module
and thread hash, and the message in the registration's ``SzLogFormat``
(``SzLogFormat/bare`` unless the options say otherwise). Native may call it
concurrently from many threads, so keep it fast and thread-safe, and never
call the engine from it. From inside a callback, calls that change sinks throw
``SzErrorKind/configuration``, and ``SzLogRegistration/unregister()`` stops
delivery without unregistering natively.

A registration unregisters when it is released; ``SzLogRegistration/leak()``
keeps it for the process lifetime. Registering a callback lowers the native
level to its minimum level if needed, and the native level stays there while
the callback is registered.

### The default sink

``SzLogging/setDefaultOutput(_:)`` sends the default sink to stderr, stdout, a
file or nowhere; ``SzLogging/setDefaultCallback(_:_:)`` makes a callback the
default sink. Changing the output keeps the default level and format. A file
is created with its parent directories, truncated when opened, and flushed
when the output is replaced, when the environment is destroyed, and at process
exit.

### Verbose logging

``SzLogging`` alone decides what native logs: the environment has no verbose
switch. Register a callback at ``SzLogLevel/trace``, or lower the default
level with ``SzLogging/setDefaultLogLevel(_:)``, before the first `get...`
call to receive the runtime setup, starting with an `SzEnvironment_init(...)`
message. Without either, native logs errors only.

### Not wrapped

The v5 `SzLogging_registerCallbackEx` family (thread-local registrations,
per-registration levels, the session name on each record) is not wrapped yet.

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
