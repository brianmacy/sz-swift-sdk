import Foundation
import Synchronization

#if canImport(Sz)
internal import Sz

/// The C `SzLogRecord` of `libSzLogging.h` (the SDK's own ``SzLogRecord``
/// shadows the name).
typealias NativeLogRecord = Sz.SzLogRecord
#else
internal import CSenzing

/// The C `SzLogRecord` of `libSzLogging.h` (the SDK's own ``SzLogRecord``
/// shadows the name).
typealias NativeLogRecord = CSenzing.SzLogRecord
#endif

/// ``SzLogging``'s static functions over the v5 native `libSzLogging` API.
///
/// Each function is at most one native call per native concept: native holds
/// every piece of logging state, so there is no instance to create or keep.
/// Each registration passes its own ``LogCallbackSlot`` to native as
/// `user_data`, with ``logTrampoline`` as the entry point and
/// ``logRelease`` as the release hook: native releases the slot exactly once,
/// after the registration is removed and no invocation of it is in flight. So
/// every call is allowed at any time, from any thread, including from inside a
/// callback, and the SDK keeps no per-thread state.
extension SzLogging {
    /// Registers a process-wide callback that receives messages from all
    /// threads at or above `options.minLevel`, lowering the native level if
    /// needed (`SzLogging_registerCallbackEx`, process scope).
    ///
    /// The returned ``SzLogRegistration`` unregisters when it is released.
    ///
    /// - Throws: ``SzErrorKind/unrecoverable`` if native refuses the
    ///   registration (process exit in progress).
    public static func registerCallback(
        _ options: SzLogCallbackOptions,
        _ callback: @escaping SzLogCallback
    ) throws(SzError) -> any SzLogRegistration {
        try register(
            options.minLevel.rawValue, options.format.rawValue, Int32(SZ_LOG_SCOPE_PROCESS.rawValue), callback)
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

    /// Registers a callback for messages logged on the calling OS thread only
    /// (`SzLogging_registerCallbackEx`, thread scope).
    ///
    /// Work the engine does on its own threads is not delivered, nor are calls
    /// made through ``SzAsyncEngine`` (its own worker threads) or after an
    /// `await` that resumed on another OS thread. The
    /// registration stays registered after its thread exits, and OS thread ids
    /// can be reused, so unregister it before the thread exits. While it lives,
    /// native lowers the effective level process-wide to `options.minLevel` if
    /// needed.
    ///
    /// - Throws: As ``registerCallback(_:_:)``.
    public static func registerThreadLocalCallback(
        _ options: SzLogCallbackOptions,
        _ callback: @escaping SzLogCallback
    ) throws(SzError) -> any SzLogRegistration {
        try register(
            options.minLevel.rawValue, options.format.rawValue, Int32(SZ_LOG_SCOPE_THREAD.rawValue), callback)
    }

    /// Collects the records logged on the calling thread until
    /// ``SzLogCapture/finish()``: one thread-local registration
    /// (``registerThreadLocalCallback(_:_:)``) whose callback owns the buffer.
    ///
    /// - Throws: As ``registerCallback(_:_:)``.
    public static func captureThreadLogs(_ options: SzLogCallbackOptions) throws(SzError) -> SzLogCapture {
        let buffer = LogRecordBuffer()
        let registration = try registerThreadLocalCallback(options, buffer.add)
        return SzLogCapture(registration: registration, buffer: buffer)
    }

    /// Makes `callback` the default sink in place of stderr, stdout or a file,
    /// at `options.minLevel` and in `options.format`, in one call
    /// (`SzLogging_setDefaultCallbackEx`).
    ///
    /// There is no handle: the callback stays until ``setDefaultOutput(_:)`` or
    /// another `setDefaultCallback` replaces it; native then releases the
    /// replaced closure. Sets the default level and format too, and marks
    /// native logging as user-configured: from then on environment
    /// initialization no longer changes the default level or format.
    ///
    /// - Throws: ``SzErrorKind/unrecoverable`` during process exit.
    public static func setDefaultCallback(
        _ options: SzLogCallbackOptions,
        _ callback: @escaping SzLogCallback
    ) throws(SzError) {
        try setDefault(options.minLevel.rawValue, options.format.rawValue, callback)
    }

    /// Sends the default sink to stderr, stdout, a file or nowhere
    /// (`SzLogging_setDefaultOutput`).
    ///
    /// The default level and format are kept. Native creates a file with any
    /// missing parent directories; ``SzLogOutput/file(_:)`` truncates it and
    /// ``SzLogOutput/appendFile(_:)`` keeps its content. A file is flushed when
    /// the output is replaced, when the environment is destroyed, and at
    /// process exit.
    ///
    /// - Throws: ``SzErrorKind/badInput`` for ``SzLogOutput/callback``
    ///   (get-only), an empty path, a path containing NUL, or a file native
    ///   cannot open (the previous output is kept);
    ///   ``SzErrorKind/unrecoverable`` during process exit.
    public static func setDefaultOutput(_ output: SzLogOutput) throws(SzError) {
        let type = output.outputType.rawValue
        switch output {
        case .callback:
            throw SzError(
                .badInput,
                message: "SzLogOutput.callback is reported by getDefaultOutput() only; use setDefaultCallback(_:_:)")
        case .stderr, .stdout, .null:
            try check(SzLogging_setDefaultOutput(type, nil), "SzLogging_setDefaultOutput")
        case .file(let path), .appendFile(let path):
            if path.contains("\0") {
                throw SzError(.badInput, message: "Log file path contains NUL: \"\(path)\"")
            }
            try check(SzLogging_setDefaultOutput(type, path), "SzLogging_setDefaultOutput(\(path))")
        }
    }

    /// The current default sink (`SzLogging_getDefaultOutput`), including a
    /// file's path and mode. The path is decoded as UTF-8: a non-UTF-8 path
    /// set by another component in the process is not returned byte for byte.
    ///
    /// - Throws: ``SzErrorKind/unrecoverable`` during process exit.
    public static func getDefaultOutput() throws(SzError) -> SzLogOutput {
        var required = 0
        var output = SzLogging_getDefaultOutput(nil, 0, &required)
        var buffer: [CChar] = []
        // The output can change between calls: retry until the buffer covers
        // the current path.
        while required > buffer.count {
            buffer = [CChar](repeating: 0, count: required)
            output = SzLogging_getDefaultOutput(&buffer, buffer.count, &required)
        }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return try outputFromNative(output, path: path)
    }

    /// Sets how the default sink formats messages
    /// (`SzLogging_setDefaultFormatter`). Registered callbacks keep their own
    /// format, and ``setDefaultOutput(_:)`` keeps this one. Marks native
    /// logging as user-configured: from then on environment initialization no
    /// longer changes the default level or format.
    ///
    /// - Throws: ``SzErrorKind/unrecoverable`` during process exit.
    public static func setDefaultFormat(_ format: SzLogFormat) throws(SzError) {
        try check(SzLogging_setDefaultFormatter(format.rawValue), "SzLogging_setDefaultFormatter")
    }

    /// The default sink's format (`SzLogging_getDefaultFormatter`).
    ///
    /// - Throws: ``SzErrorKind/unrecoverable`` during process exit.
    public static func getDefaultFormat() throws(SzError) -> SzLogFormat {
        try formatFromNative(SzLogging_getDefaultFormatter())
    }

    /// Sets the default sink's level (`SzLogging_setLogLevel`). Registered
    /// callbacks keep their own levels. Marks native logging as
    /// user-configured: from then on environment initialization no longer
    /// changes the default level or format.
    ///
    /// - Throws: ``SzErrorKind/unrecoverable`` during process exit.
    public static func setDefaultLogLevel(_ level: SzLogLevel) throws(SzError) {
        try check(SzLogging_setLogLevel(level.rawValue), "SzLogging_setLogLevel")
    }

    /// The default sink's level, exactly what ``setDefaultLogLevel(_:)`` or
    /// ``setDefaultCallback(_:_:)`` last set (`SzLogging_getDefaultLogLevel`).
    ///
    /// - Throws: ``SzErrorKind/unrecoverable`` during process exit.
    public static func getDefaultLogLevel() throws(SzError) -> SzLogLevel {
        try levelFromNative(SzLogging_getDefaultLogLevel(), "SzLogging_getDefaultLogLevel")
    }

    /// The effective level (`SzLogging_getLogLevel`): the minimum over the
    /// default sink and every registered callback. A message below it is not
    /// even formatted.
    ///
    /// - Throws: ``SzErrorKind/unrecoverable`` during process exit.
    public static func getEffectiveLogLevel() throws(SzError) -> SzLogLevel {
        try levelFromNative(SzLogging_getLogLevel(), "SzLogging_getLogLevel")
    }

    // MARK: - Native calls with raw arguments

    /// `SzLogging_registerCallbackEx` with native level, format and scope
    /// values. The public functions pass only valid ones, so native refuses
    /// only during process exit.
    static func register(
        _ minLevel: Int32, _ format: Int32, _ scope: Int32, _ callback: @escaping SzLogCallback
    ) throws(SzError) -> SzCoreLogRegistration {
        let slot = LogCallbackSlot(callback)
        // Native owns this reference from here and releases it through
        // logRelease, unless it refuses the registration.
        let userData = Unmanaged.passRetained(slot).toOpaque()
        guard
            let handle = SzLogging_registerCallbackEx(logTrampoline, userData, logRelease, minLevel, format, scope)
        else {
            Unmanaged<LogCallbackSlot>.fromOpaque(userData).release()
            throw SzError(.unrecoverable, message: "SzLogging_registerCallbackEx: registration refused")
        }
        return SzCoreLogRegistration(handle: handle, slot: slot)
    }

    /// `SzLogging_setDefaultCallbackEx` with native level and format values.
    static func setDefault(_ minLevel: Int32, _ format: Int32, _ callback: @escaping SzLogCallback) throws(SzError) {
        let userData = Unmanaged.passRetained(LogCallbackSlot(callback)).toOpaque()
        let status = SzLogging_setDefaultCallbackEx(logTrampoline, userData, logRelease, minLevel, format)
        if status != 0 {
            // Refused: native never calls release, so the reference is ours.
            Unmanaged<LogCallbackSlot>.fromOpaque(userData).release()
        }
        try check(status, "SzLogging_setDefaultCallbackEx")
    }

    // MARK: - Native returns

    /// Throws for a non-zero `libSzLogging` status (see ``statusError(_:_:what:)``).
    static func check(_ status: Int32, _ function: String) throws(SzError) {
        if status != 0 {
            throw statusError(status, function, what: "status")
        }
    }

    /// The error for a `libSzLogging` status or getter return that is not a
    /// valid value: -1 invalid argument and -2 the output could not be opened
    /// (``SzErrorKind/badInput``), -3 process exit in progress
    /// (``SzErrorKind/unrecoverable``), anything else
    /// ``SzErrorKind/general``.
    static func statusError(_ value: Int32, _ function: String, what: String) -> SzError {
        switch value {
        case -1:
            SzError(.badInput, message: "\(function): invalid argument")
        case -2:
            SzError(.badInput, message: "\(function): the output could not be opened; the previous output is kept")
        case -3:
            SzError(.unrecoverable, message: "\(function): refused, process exit in progress")
        default:
            SzError(.general, message: "\(function): unexpected \(what) \(value)")
        }
    }

    /// A native level getter's return as an ``SzLogLevel``.
    static func levelFromNative(_ value: Int32, _ function: String) throws(SzError) -> SzLogLevel {
        guard let level = SzLogLevel(rawValue: value) else {
            throw statusError(value, function, what: "level")
        }
        return level
    }

    /// A native `SzLogging_getDefaultFormatter` return as an ``SzLogFormat``.
    static func formatFromNative(_ value: Int32) throws(SzError) -> SzLogFormat {
        guard let format = SzLogFormat(rawValue: value) else {
            throw statusError(value, "SzLogging_getDefaultFormatter", what: "format")
        }
        return format
    }

    /// A native `SzLogging_getDefaultOutput` return as an ``SzLogOutput``;
    /// `path` is the file path native copied out.
    static func outputFromNative(_ value: Int32, path: String) throws(SzError) -> SzLogOutput {
        switch SzLogOutputType(rawValue: value) {
        case .stderr: .stderr
        case .stdout: .stdout
        case .null: .null
        case .callback: .callback
        case .file: .file(path)
        case .fileAppend: .appendFile(path)
        case nil: throw statusError(value, "SzLogging_getDefaultOutput", what: "output")
        }
    }
}

/// One registration's callback, passed to native as `user_data`. Native holds
/// one reference and releases it through ``logRelease``.
final class LogCallbackSlot: Sendable {
    let callback: SzLogCallback
    /// Cleared when the registration is unregistered, so an invocation that
    /// has not yet reached the check does not call the callback; one already
    /// past it may still run until it returns.
    let active = Atomic(true)

    init(_ callback: @escaping SzLogCallback) {
        self.callback = callback
    }

    /// Delivers a native record unless the registration was deactivated.
    func deliver(_ record: UnsafePointer<NativeLogRecord>) {
        let fields = LogRecordFields(record)
        guard let module = fields.module, let message = fields.message else {
            return
        }
        // Out of range, or OFF (a filter value, never a message level): drop.
        guard active.load(ordering: .acquiring), let level = SzLogLevel(rawValue: fields.level), level != .off
        else {
            return
        }
        callback(
            SzLogRecord(
                level: level,
                rawModule: String(cString: module),
                message: String(cString: message),
                timestampNs: fields.timestampNs,
                threadID: fields.threadID,
                session: fields.session.map { String(cString: $0) }
            ))
    }
}

/// The fields of a native record, each read on its own through the pointer
/// (`pointee` is an addressor, so a stored field is loaded at its offset): a
/// record from an older `libSz` is shorter than this SDK's `SzLogRecord`, so it
/// is never copied as a whole struct, and the appended `session` is read only
/// when `size` covers it (`SZ_LOG_RECORD_HAS_SESSION`).
struct LogRecordFields {
    /// Where `session` ends: a record of at least this size carries it.
    static let sessionEnd = MemoryLayout<NativeLogRecord>.offset(of: \.session).map {
        $0 + MemoryLayout<UnsafePointer<CChar>?>.size
    }

    let level: Int32
    let module: UnsafePointer<CChar>?
    let message: UnsafePointer<CChar>?
    let timestampNs: Int64
    let threadID: UInt64
    let session: UnsafePointer<CChar>?

    init(_ record: UnsafePointer<NativeLogRecord>) {
        level = record.pointee.level
        module = record.pointee.module
        message = record.pointee.message
        timestampNs = record.pointee.timestamp_ns
        threadID = record.pointee.thread_id
        if let end = Self.sessionEnd, record.pointee.size >= end {
            session = record.pointee.session
        } else {
            session = nil
        }
    }
}

/// The native entry point for every registration (`SzLogCallbackEx`);
/// `userData` is the registration's own ``LogCallbackSlot``, which native
/// releases only after this returns.
let logTrampoline: NativeLogCallback = { record, userData in
    guard let record, let userData else {
        return
    }
    Unmanaged<LogCallbackSlot>.fromOpaque(userData).takeUnretainedValue().deliver(record)
}

/// The native release hook for every registration and default callback
/// (`SzLogRelease`): drops native's reference to the slot, and with it the
/// closure. Native calls it exactly once, when nothing can invoke the slot any
/// more.
let logRelease: NativeLogRelease = { userData in
    guard let userData else {
        return
    }
    Unmanaged<LogCallbackSlot>.fromOpaque(userData).release()
}

/// The C `SzLogCallbackEx` signature from `libSzLogging.h`.
typealias NativeLogCallback = @convention(c) (UnsafePointer<NativeLogRecord>?, UnsafeMutableRawPointer?) -> Void

/// The C `SzLogRelease` signature from `libSzLogging.h`.
typealias NativeLogRelease = @convention(c) (UnsafeMutableRawPointer?) -> Void

final class SzCoreLogRegistration: SzLogRegistration {
    private static let registered: UInt8 = 0
    private static let unregistered: UInt8 = 1
    private static let leaked: UInt8 = 2

    /// Native's handle: an id native never reuses, so a call with it after
    /// unregistering is refused (-1), never applied to another registration.
    /// Immutable, and every `SzLogging_*` function takes it from any thread.
    nonisolated(unsafe) private let handle: UnsafeMutableRawPointer
    /// Native's slot, NOT retained here: native owns it and releases it after
    /// ``unregister()``, so the closure does not outlive the registration. It
    /// is touched only before that native call.
    private let slot: Unmanaged<LogCallbackSlot>
    private let state = Atomic(registered)

    init(handle: UnsafeMutableRawPointer, slot: LogCallbackSlot) {
        self.handle = handle
        self.slot = Unmanaged.passUnretained(slot)
    }

    deinit {
        unregister()
    }

    var isRegistered: Bool {
        state.load(ordering: .acquiring) != Self.unregistered
    }

    func unregister() {
        guard
            state.compareExchange(
                expected: Self.registered, desired: Self.unregistered, ordering: .acquiringAndReleasing
            )
            .exchanged
        else {
            return
        }
        // Native has not released the slot: that happens only after the call
        // below. Deactivating it stops invocations native already started.
        slot.takeUnretainedValue().active.store(false, ordering: .releasing)
        // Native releases the slot: before this returns outside a callback,
        // after the last invocation in flight inside one. On -3 (process exit)
        // native keeps the registration and leaks the slot, which is all that
        // is left to do then.
        _ = SzLogging_unregisterCallback(handle)
    }

    func leak() {
        _ = state.compareExchange(expected: Self.registered, desired: Self.leaked, ordering: .acquiringAndReleasing)
    }

    func setLevel(_ minLevel: SzLogLevel) throws(SzError) {
        try SzLogging.check(SzLogging_setCallbackLevel(handle, minLevel.rawValue), "SzLogging_setCallbackLevel")
    }

    func getLevel() throws(SzError) -> SzLogLevel {
        try SzLogging.levelFromNative(SzLogging_getCallbackLevel(handle), "SzLogging_getCallbackLevel")
    }
}
