import Foundation
import Synchronization

/// A native log severity, from most to least verbose, mirroring the C#
/// `SzLogLevel` (`libSzLogging.h` `SzLogLevel`).
///
/// Levels are ordered, so `level >= .warn` reads naturally. ``off`` is a
/// filter value only: no message is ever logged at it.
public enum SzLogLevel: Int32, CaseIterable, Comparable, Sendable, CustomStringConvertible {
    /// `SZ_LOG_LEVEL_TRACE`: execution flow.
    case trace = 0
    /// `SZ_LOG_LEVEL_DEBUG`: debug information.
    case debug = 1
    /// `SZ_LOG_LEVEL_INFO`: informational messages.
    case info = 2
    /// `SZ_LOG_LEVEL_WARN`: warnings.
    case warn = 3
    /// `SZ_LOG_LEVEL_ERROR`: errors.
    case error = 4
    /// `SZ_LOG_LEVEL_CRITICAL`: critical errors.
    case critical = 5
    /// `SZ_LOG_LEVEL_OFF`: disables logging.
    case off = 6

    /// Parses a level name, mirroring C# `ParseSzLogLevel`.
    ///
    /// Case-insensitive; surrounding whitespace is ignored and `WARNING` is
    /// accepted for ``warn``.
    ///
    /// - Throws: ``SzErrorKind/badInput`` for an unknown name.
    public init(parsing text: String) throws(SzError) {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if name == "WARNING" {
            name = "WARN"
        }
        guard let level = Self.allCases.first(where: { $0.description == name }) else {
            throw SzError(.badInput, message: "Unknown log level: \"\(text)\"")
        }
        self = level
    }

    /// The canonical upper-case name: `TRACE`, `DEBUG`, `INFO`, `WARN`,
    /// `ERROR`, `CRITICAL` or `OFF`.
    public var description: String {
        switch self {
        case .trace: "TRACE"
        case .debug: "DEBUG"
        case .info: "INFO"
        case .warn: "WARN"
        case .error: "ERROR"
        case .critical: "CRITICAL"
        case .off: "OFF"
        }
    }

    public static func < (lhs: SzLogLevel, rhs: SzLogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// How native formats a log message, mirroring the C# `SzLogFormat`
/// (`libSzLogging.h` `SzLogFormat`).
public enum SzLogFormat: Int32, CaseIterable, Sendable, CustomStringConvertible {
    /// `SZ_LOG_FORMAT_LEGACY`: `YYYY-MM-DD HH:MM:SS.mmm [module:hash] SEV: msg`.
    case legacy = 0
    /// `SZ_LOG_FORMAT_JSONL`: one JSON object per message.
    case jsonl = 1
    /// `SZ_LOG_FORMAT_BARE`: the message only, no metadata.
    case bare = 2
    /// `SZ_LOG_FORMAT_DEFAULT`: for the default sink, spdlog's default pattern
    /// `[YYYY-MM-DD HH:MM:SS.mmm] [module] [level] msg` in local time (native's
    /// format before the first initialization); for a registered callback,
    /// the message only, as ``bare``.
    case `default` = 3

    /// Parses a format name, mirroring C# `ParseSzLogFormat`.
    ///
    /// Case-insensitive; surrounding whitespace is ignored and `JSON` is
    /// accepted for ``jsonl``.
    ///
    /// - Throws: ``SzErrorKind/badInput`` for an unknown name.
    public init(parsing text: String) throws(SzError) {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if name == "JSON" {
            name = "JSONL"
        }
        guard let format = Self.allCases.first(where: { $0.description == name }) else {
            throw SzError(.badInput, message: "Unknown log format: \"\(text)\"")
        }
        self = format
    }

    /// The canonical upper-case name: `LEGACY`, `JSONL`, `BARE` or `DEFAULT`.
    public var description: String {
        switch self {
        case .legacy: "LEGACY"
        case .jsonl: "JSONL"
        case .bare: "BARE"
        case .default: "DEFAULT"
        }
    }
}

/// Where the default sink writes, mirroring the C# `SzLogOutputType`
/// (`libSzLogging.h` `SzLogOutputType`).
public enum SzLogOutputType: Int32, CaseIterable, Sendable {
    /// `SZ_LOG_OUTPUT_STDERR`: standard error (the native default).
    case stderr = 0
    /// `SZ_LOG_OUTPUT_STDOUT`: standard output.
    case stdout = 1
    /// `SZ_LOG_OUTPUT_FILE`: a file, truncated when opened.
    case file = 2
    /// `SZ_LOG_OUTPUT_NULL`: discarded (registered callbacks still receive).
    case null = 3
    /// `SZ_LOG_OUTPUT_CALLBACK`: a default callback is set. Reported by
    /// ``SzLogging/getDefaultOutput()`` only.
    case callback = 4
    /// `SZ_LOG_OUTPUT_FILE_APPEND`: a file, appended to.
    case fileAppend = 5
}

/// A default-sink destination for ``SzLogging/setDefaultOutput(_:)``, as
/// ``SzLogging/getDefaultOutput()`` reports it, mirroring the C#
/// `SzLogOutput`.
public enum SzLogOutput: Hashable, Sendable {
    /// Standard error (the native default).
    case stderr
    /// Standard output.
    case stdout
    /// Discard default output; registered callbacks still receive messages.
    case null
    /// A file, created (with its parent directories) if missing and truncated
    /// when native opens it.
    case file(String)
    /// A file, created (with its parent directories) if missing; native keeps
    /// what is already there and appends.
    case appendFile(String)
    /// A default callback is set. Reported by ``SzLogging/getDefaultOutput()``
    /// only: install one with ``SzLogging/setDefaultCallback(_:_:)``.
    case callback

    /// The destination kind.
    public var outputType: SzLogOutputType {
        switch self {
        case .stderr: .stderr
        case .stdout: .stdout
        case .null: .null
        case .file: .file
        case .appendFile: .fileAppend
        case .callback: .callback
        }
    }

    /// The file path for ``file(_:)`` and ``appendFile(_:)``; `nil` otherwise.
    public var path: String? {
        switch self {
        case .file(let path), .appendFile(let path): path
        case .stderr, .stdout, .null, .callback: nil
        }
    }
}

/// The level and format a log callback receives, mirroring the C#
/// `SzLogCallbackOptions`.
public struct SzLogCallbackOptions: Hashable, Sendable {
    /// Messages below this level are filtered out.
    public var minLevel: SzLogLevel
    /// How native formats each message. Defaults to ``SzLogFormat/bare``, so
    /// ``SzLogRecord/message`` is the message alone.
    public var format: SzLogFormat

    /// Creates options.
    public init(minLevel: SzLogLevel, format: SzLogFormat = .bare) {
        self.minLevel = minLevel
        self.format = format
    }

    /// Returns a copy with another format (C# `WithFormat`).
    public func withFormat(_ format: SzLogFormat) -> SzLogCallbackOptions {
        var copy = self
        copy.format = format
        return copy
    }
}

/// One native log message delivered to a callback, mirroring the C#
/// `SzLogRecord`.
public struct SzLogRecord: Hashable, Sendable {
    /// The message severity (never ``SzLogLevel/off``).
    public let level: SzLogLevel
    /// The native module, `rawModule` up to its last `:`.
    public let module: String
    /// The logging thread's hash, `rawModule` after its last `:` (empty if
    /// `rawModule` has none).
    public let threadHash: String
    /// The message, formatted as the registration's ``SzLogFormat`` asks.
    public let message: String
    /// The module exactly as native reported it, e.g. `szstatic:82eb15f5faba9bab`.
    public let rawModule: String
    /// When native logged the message: UTC nanoseconds since the Unix epoch.
    public let timestampNs: Int64?
    /// The OS thread id of the logging thread (the id thread-local
    /// registrations filter on).
    public let threadID: UInt64?
    /// The session the message was logged for: the name the environment opened
    /// it with (its `instanceName`). `nil` for a process-level message
    /// (runtime initialization and destruction, the logging API itself,
    /// threads no session owns).
    public let session: String?

    /// Creates a record, splitting `rawModule` into ``module`` and
    /// ``threadHash``.
    public init(
        level: SzLogLevel,
        rawModule: String,
        message: String,
        timestampNs: Int64? = nil,
        threadID: UInt64? = nil,
        session: String? = nil
    ) {
        self.level = level
        self.rawModule = rawModule
        self.message = message
        self.timestampNs = timestampNs
        self.threadID = threadID
        self.session = session
        if let colon = rawModule.lastIndex(of: ":") {
            module = String(rawModule[..<colon])
            threadHash = String(rawModule[rawModule.index(after: colon)...])
        } else {
            module = rawModule
            threadHash = ""
        }
    }

    /// When native logged the message, from ``timestampNs``.
    public var timestamp: Date? {
        timestampNs.map { Date(timeIntervalSince1970: Double($0) / 1_000_000_000) }
    }
}

/// A log callback. Native may call it concurrently from many threads, so it
/// must be thread-safe and fast. Errors cannot escape it.
public typealias SzLogCallback = @Sendable (SzLogRecord) -> Void

/// A registered log callback, mirroring the C# `SzLogRegistration`.
///
/// The callback stays registered until ``unregister()`` or until the
/// registration is released. ``leak()`` keeps it for the process lifetime.
///
/// Native owns the end of the callback's life: it releases the closure (and
/// everything it captured) exactly once, after the registration is removed
/// and no invocation of it is in flight.
public protocol SzLogRegistration: AnyObject, Sendable {
    /// Stops delivery and unregisters the callback. Idempotent.
    ///
    /// Outside any log callback, native waits for invocations in flight on
    /// other threads, and the closure has been released when this returns.
    /// Inside a log callback (its own or another's), or inside a release hook
    /// (a released closure that held another registration or a capture), new
    /// deliveries stop and this returns without waiting: invocations already
    /// running on other threads may finish, and native releases the closure
    /// when the last of them returns.
    func unregister()

    /// Keeps the callback registered for the process lifetime, even after
    /// this object is released.
    func leak()

    /// Whether the callback still receives messages.
    var isRegistered: Bool { get }

    /// Changes this callback's minimum level in place
    /// (`SzLogging_setCallbackLevel`); native recomputes the effective level.
    ///
    /// - Throws: ``SzErrorKind/badInput`` once the callback is unregistered.
    func setLevel(_ minLevel: SzLogLevel) throws(SzError)

    /// This callback's current minimum level (`SzLogging_getCallbackLevel`).
    ///
    /// - Throws: ``SzErrorKind/badInput`` once the callback is unregistered.
    func getLevel() throws(SzError) -> SzLogLevel
}

/// The records logged on one thread, collected until ``finish()``. Created by
/// ``SzLogging/captureThreadLogs(_:)``.
///
/// It is one thread-local registration whose callback owns the buffer. Work
/// the engine does on its own threads is not captured, nor are calls made
/// through ``SzAsyncEngine`` (its own worker threads) or after an `await` that
/// resumed on another OS thread. Releasing it without
/// ``finish()`` ends the capture.
public final class SzLogCapture: Sendable {
    private let registration: any SzLogRegistration
    private let buffer: LogRecordBuffer
    /// Serializes ``finish()``: the unregister and the take run as one step,
    /// so a concurrent call cannot take a partial buffer while the first waits
    /// for an invocation in flight. The callback takes only the buffer's lock,
    /// never this one, so waiting for it here cannot deadlock.
    private let finishing = Mutex<Void>(())

    init(registration: any SzLogRegistration, buffer: LogRecordBuffer) {
        self.registration = registration
        self.buffer = buffer
    }

    /// Unregisters, then returns everything captured. Concurrent and later
    /// calls return an empty array: the first call waits for any invocation in
    /// flight and returns its records too.
    public func finish() -> [SzLogRecord] {
        finishing.withLock { _ in
            registration.unregister()
            return buffer.take()
        }
    }
}

/// The buffer a capture's callback appends to.
final class LogRecordBuffer: Sendable {
    private let records = Mutex<[SzLogRecord]>([])

    func add(_ record: SzLogRecord) {
        records.withLock { $0.append(record) }
    }

    /// Returns the records so far and empties the buffer.
    func take() -> [SzLogRecord] {
        records.withLock { records in
            defer { records = [] }
            return records
        }
    }
}

/// Senzing native logging (`libSzLogging`): a static interface.
///
/// Logging is process-global native state with one implementation,
/// independent of every ``SzEnvironment``: there is no instance to create,
/// keep alive or destroy. The only lifetimes are the environment's and each
/// ``SzLogRegistration``'s, and neither has to outlive the other. Configure
/// logging before, during or after an environment's life: the environment uses
/// whatever is configured.
///
/// Every call is safe at any time, from any thread, also while an environment
/// is initialized and from inside a log callback.
///
/// ```swift
/// // No environment needed: register before one starts to capture its
/// // initialization messages.
/// let registration = try SzLogging.registerCallback(minLevel: .info) { record in
///     print("[\(record.level)] \(record.message)")
/// }
/// try SzLogging.setDefaultOutput(.null)
/// ```
public enum SzLogging {}
