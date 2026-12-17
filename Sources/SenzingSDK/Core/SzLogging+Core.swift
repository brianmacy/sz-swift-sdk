import Foundation
import Synchronization

#if canImport(Sz)
import Sz
#else
import CSenzing
#endif

/// ``SzLogging``'s static functions over the native `libSzLogging` API.
///
/// Native holds every piece of logging state, so there is no instance to
/// create or keep.
extension SzLogging {
    /// Registers a process-wide callback that receives messages from all
    /// threads at or above `options.minLevel`, lowering the native level if
    /// needed (`SzLogging_registerCallbackWithFormat`).
    ///
    /// The returned ``SzLogRegistration`` unregisters when it is released.
    /// Register only before the first subsystem is initialized or after the
    /// environment is destroyed (see ``SzLogging``).
    ///
    /// - Throws: ``SzErrorKind/configuration`` inside a log callback;
    ///   ``SzErrorKind/unrecoverable`` if native refuses the registration.
    public static func registerCallback(
        _ options: SzLogCallbackOptions,
        _ callback: @escaping SzLogCallback
    ) throws(SzError) -> any SzLogRegistration {
        try LogCallbackDepth.refuseInside("registering a log callback")
        let shell = LogCallbackShell.permanent(callback)
        let handle = LoggingLock.run {
            SzLogging_registerCallbackWithFormat(
                logTrampoline,
                shell.userData,
                options.minLevel.rawValue,
                options.format.rawValue
            )
        }
        return try SzCoreLogRegistration.adopt(handle, shell: shell)
    }

    /// Registers a callback for messages at or above `minLevel` in the
    /// ``SzLogFormat/bare`` format.
    ///
    /// - Throws: As ``registerCallback(_:_:)``.
    public static func registerCallback(
        minLevel: SzLogLevel,
        _ callback: @escaping SzLogCallback
    ) throws(SzError) -> any SzLogRegistration {
        try registerCallback(SzLogCallbackOptions(minLevel: minLevel), callback)
    }

    /// Makes `callback` the default sink in place of stderr, stdout or a file
    /// (`SzLogging_setDefaultCallback`).
    ///
    /// A default callback replaced by another, or by
    /// ``setDefaultOutput(_:)``, stops receiving messages and is released once
    /// no call to it is running.
    ///
    /// On Senzing 4.5, give a default callback the ``SzLogFormat/bare``,
    /// ``SzLogFormat/legacy`` or ``SzLogFormat/jsonl`` format when more than
    /// one thread logs. Native serializes nothing in the default callback's
    /// sink, and its ``SzLogFormat/default`` formatter rewrites a cached
    /// timestamp for every message, so concurrent messages race inside
    /// native. Registered callbacks and the stderr, stdout, file and null
    /// outputs are unaffected.
    ///
    /// - Throws: ``SzErrorKind/configuration`` inside a log callback.
    public static func setDefaultCallback(
        _ options: SzLogCallbackOptions,
        _ callback: @escaping SzLogCallback
    ) throws(SzError) {
        try LogCallbackDepth.refuseInside("setDefaultCallback")
        let shell = LogCallbackShell.permanent(callback)
        let replaced = LoggingLock.run {
            _ = SzLogging_setDefaultCallback(logTrampoline, shell.userData, options.minLevel.rawValue)
            // setDefaultCallback installs the legacy format; apply the requested one.
            if options.format != .legacy {
                SzLogging_setDefaultFormatter(options.format.rawValue)
            }
            return DefaultSinkCallback.replace(with: shell)
        }
        replaced?.retire()
    }

    /// Sends the default sink to stderr, stdout, a file or nowhere
    /// (`SzLogging_setDefaultOutput`).
    ///
    /// Native resets the default format to ``SzLogFormat/legacy`` when the
    /// output changes, so call ``setDefaultFormat(_:)`` afterwards. A file is
    /// truncated, as native opens it, and flushed when the output is replaced
    /// and at process exit. A default callback this replaces stops receiving
    /// messages.
    ///
    /// - Throws: ``SzErrorKind/badInput`` for an empty file path or one that
    ///   cannot be opened for writing with truncation, before the default
    ///   output changes; ``SzErrorKind/configuration`` inside a log callback.
    public static func setDefaultOutput(_ output: SzLogOutput) throws(SzError) {
        try LogCallbackDepth.refuseInside("setDefaultOutput")
        let path = try output.path.map { (path) throws(SzError) in try writableLogFile(path) }
        let replaced = LoggingLock.run {
            SzLogging_setDefaultOutput(output.outputType.rawValue, path)
            return DefaultSinkCallback.replace(with: nil)
        }
        replaced?.retire()
    }

    /// Sets how the default sink formats messages
    /// (`SzLogging_setDefaultFormatter`).
    ///
    /// On Senzing 4.5, avoid ``SzLogFormat/default`` while a default callback
    /// is the default sink and more than one thread logs (see
    /// ``setDefaultCallback(_:_:)``).
    ///
    /// - Throws: ``SzErrorKind/configuration`` inside a log callback.
    public static func setDefaultFormat(_ format: SzLogFormat) throws(SzError) {
        try LogCallbackDepth.refuseInside("setDefaultFormat")
        LoggingLock.run { SzLogging_setDefaultFormatter(format.rawValue) }
    }

    /// Sets the native log level (`SzLogging_setLogLevel`), at any time,
    /// including while logging threads run and from inside a log callback.
    /// The SDK serializes it against its other logging calls. Native keeps
    /// the level no higher than the lowest registered callback's minimum
    /// level.
    public static func setDefaultLogLevel(_ level: SzLogLevel) {
        LoggingLock.run { SzLogging_setLogLevel(level.rawValue) }
    }

    /// Returns the level native currently logs at (`SzLogging_getLogLevel`).
    public static func getEffectiveLogLevel() -> SzLogLevel {
        // Native reads only the logger's atomic level, not the sink list, so
        // this takes no lock. It returns a SzLogLevel value; clamp so the
        // result is total.
        SzLogLevel.allCases[Int(min(max(SzLogging_getLogLevel(), 0), SzLogLevel.off.rawValue))]
    }

    /// Validates a log file path: creates its parent directories and opens it
    /// as native will (write, create, truncate), so an unusable path is
    /// reported before the default output changes. Native would only log the
    /// failure and keep its previous output, after the SDK had retired a
    /// default callback.
    static func writableLogFile(_ path: String) throws(SzError) -> String {
        if path.isEmpty || path.contains("\0") {
            throw SzError(.badInput, message: "Log file path must be non-empty and contain no NUL: \"\(path)\"")
        }
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        // Native truncates the file when it opens it, so this does too.
        guard let file = fopen(path, "w") else {
            let reason = String(cString: strerror(errno))
            throw SzError(.badInput, message: "Cannot open log file \"\(path)\" for writing: \(reason)")
        }
        fclose(file)
        return path
    }
}

extension LogCallbackShell {
    /// Delivers a native message: a valid message level (never OFF, a filter
    /// value) becomes an ``SzLogRecord`` for the callback.
    func deliver(level: Int32, module: UnsafePointer<CChar>, message: UnsafePointer<CChar>) {
        invoke { () -> SzLogRecord? in
            guard let level = SzLogLevel(rawValue: level), level != .off else {
                return nil
            }
            return SzLogRecord(level: level, rawModule: String(cString: module), message: String(cString: message))
        }
    }
}

/// The native entry point for every callback; `userData` is the callback's
/// permanent ``LogCallbackShell``.
let logTrampoline: NativeLogCallback = { level, module, message, userData in
    guard let module, let message, let userData else {
        return
    }
    Unmanaged<LogCallbackShell>.fromOpaque(userData).takeUnretainedValue()
        .deliver(level: level, module: module, message: message)
}

/// The C `SzLogCallback` signature from `libSzLogging.h`.
typealias NativeLogCallback =
    @convention(c) (
        Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafeMutableRawPointer?
    ) -> Void

final class SzCoreLogRegistration: SzLogRegistration {
    /// Wraps a native registration handle, or retires `shell` and throws
    /// when native refused it.
    static func adopt(
        _ handle: UnsafeMutableRawPointer?, shell: LogCallbackShell
    ) throws(SzError) -> SzCoreLogRegistration {
        guard let handle else {
            shell.retire()
            throw SzError(.unrecoverable, message: "SzLogging_registerCallbackWithFormat: registration refused")
        }
        return SzCoreLogRegistration(handle: handle, shell: shell)
    }

    private enum State {
        case registered(UnsafeMutableRawPointer)
        case released
    }

    private let shell: LogCallbackShell
    private let state: Locked<State>

    init(handle: UnsafeMutableRawPointer, shell: LogCallbackShell) {
        self.shell = shell
        self.state = Locked(.registered(handle))
    }

    deinit {
        unregister()
    }

    var isRegistered: Bool {
        shell.isActive
    }

    func unregister() {
        guard let handle = take() else {
            return
        }
        shell.deactivate()
        // Native cannot unregister from inside a callback: delivery is off,
        // and the native registration stays, inactive, for the process.
        if !LogCallbackDepth.isInside {
            LoggingLock.run { SzLogging_unregisterCallback(handle) }
        }
        // Native may still call the shell (a call already running, or at
        // process exit, when native ignores unregistration); the shell stays
        // valid, and only the callback is released once idle.
        shell.releaseIfIdle()
    }

    func leak() {
        _ = take()
    }

    /// Takes the native handle, leaving the registration released.
    private func take() -> UnsafeMutableRawPointer? {
        state.withLock { state in
            guard case .registered(let handle) = state else {
                return nil
            }
            state = .released
            return handle
        }
    }
}

/// How deep the current thread is inside SDK log callbacks.
enum LogCallbackDepth {
    private static let depth = ThreadDepth()

    static var isInside: Bool {
        depth.isInside
    }

    static func during(_ body: () -> Void) {
        depth.during(body)
    }

    static func refuseInside(_ operation: String) throws(SzError) {
        if isInside {
            throw SzError(.configuration, message: "\(operation) is not allowed inside a log callback")
        }
    }
}
