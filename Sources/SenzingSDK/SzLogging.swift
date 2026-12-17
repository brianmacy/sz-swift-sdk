import Foundation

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
    /// `SZ_LOG_FORMAT_DEFAULT`: the raw payload, unformatted.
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
}

/// A default-sink destination for ``SzLogging/setDefaultOutput(_:)``,
/// mirroring the C# `SzLogOutput`.
public enum SzLogOutput: Hashable, Sendable {
    /// Standard error (the native default).
    case stderr
    /// Standard output.
    case stdout
    /// Discard default output; registered callbacks still receive messages.
    case null
    /// A file, created (with its parent directories) if missing. Native
    /// truncates an existing file when it opens it.
    case file(String)

    /// The destination kind.
    public var outputType: SzLogOutputType {
        switch self {
        case .stderr: .stderr
        case .stdout: .stdout
        case .null: .null
        case .file: .file
        }
    }

    /// The file path for ``file(_:)``; `nil` otherwise.
    public var path: String? {
        if case .file(let path) = self {
            return path
        }
        return nil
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

    /// Creates a record, splitting `rawModule` into ``module`` and
    /// ``threadHash``.
    public init(level: SzLogLevel, rawModule: String, message: String) {
        self.level = level
        self.rawModule = rawModule
        self.message = message
        if let colon = rawModule.lastIndex(of: ":") {
            module = String(rawModule[..<colon])
            threadHash = String(rawModule[rawModule.index(after: colon)...])
        } else {
            module = rawModule
            threadHash = ""
        }
    }
}

/// A log callback. Native may call it concurrently from many threads, so it
/// must be thread-safe and fast. Errors cannot escape it.
///
/// Never call ``SzLogging`` while holding a lock the callback also takes: on a
/// native failure path, native logs on the calling thread during the call,
/// and the callback would deadlock on that lock.
public typealias SzLogCallback = @Sendable (SzLogRecord) -> Void

/// A registered log callback, mirroring the C# `SzLogRegistration`.
///
/// The callback stays registered until ``unregister()`` or until the
/// registration is released. ``leak()`` keeps it for the process lifetime.
public protocol SzLogRegistration: AnyObject, Sendable {
    /// Stops delivery and unregisters the callback. Idempotent.
    ///
    /// The callback, and what it captures, is released once no call to it is
    /// running: here, or on a native logging thread as the last running call
    /// returns. Released there, a capture's `deinit` runs as if inside a log
    /// callback (sink changes throw, and unregistration skips native).
    ///
    /// Called from inside a log callback, delivery stops at once but native
    /// unregistration is skipped (it cannot run inside a callback): native
    /// keeps the registration, inactive, for the process. Native still formats
    /// each message for it, and it keeps the effective level lowered to its
    /// minimum level.
    func unregister()

    /// Keeps the callback registered for the process lifetime, even after
    /// this object is released.
    func leak()

    /// Whether the callback still receives messages.
    var isRegistered: Bool { get }
}

/// Senzing native logging (`libSzLogging`): a static interface.
///
/// Logging is process-global native state with one implementation,
/// independent of every ``SzEnvironment``: there is no instance to create,
/// keep alive or destroy, and no environment is needed. The environment uses
/// whatever logging is configured.
///
/// ## The Senzing 4.5 usage rule
///
/// Native rebuilds its sink list without locking it against threads that are
/// logging. Register and unregister callbacks (including releasing an
/// ``SzLogRegistration``), and change the default callback, output or format,
/// only before the first subsystem is initialized or after the environment is
/// destroyed. The first initialization is the first call that initializes any
/// subsystem the environment exposes: ``SzEnvironment/getEngine()``,
/// ``SzEnvironment/getDiagnostic()``, ``SzEnvironment/getConfigManager()``,
/// ``SzEnvironment/getProduct()``, or ``SzEnvironment/getActiveConfigID()``
/// (which initializes the engine).
///
/// Breaking the rule is undefined behavior inside native. The SDK keeps its
/// own memory valid (it never frees anything native can still call), but it
/// cannot make native safe.
///
/// ``setDefaultLogLevel(_:)`` and ``getEffectiveLogLevel()`` are safe at any
/// time, while logging threads run. The SDK serializes its native logging
/// calls under one process-wide lock, so a level change never races another
/// SDK logging call.
///
/// ## Callbacks
///
/// Calls that change sinks throw ``SzErrorKind/configuration`` when made from
/// inside a log callback. Never call ``SzLogging`` while holding a lock a
/// callback also takes: on a native failure path, native logs on the calling
/// thread during the call, which then deadlocks. A registration unregistered
/// or released inside a callback stops delivery at once, but native keeps it,
/// inactive, for the process (see ``SzLogRegistration/unregister()``).
///
/// Native never reports when it is done with a callback, and at process exit
/// it ignores unregistration. So the small object native holds for each
/// callback is intentionally never freed; only the callback and what it
/// captures are released, once no call to it is running.
///
/// ```swift
/// // No environment needed: register before one starts, to also capture its
/// // initialization messages.
/// let registration = try SzLogging.registerCallback(minLevel: .info) { record in
///     print("[\(record.level)] \(record.message)")
/// }
/// try SzLogging.setDefaultOutput(.null)
/// ```
public enum SzLogging {}
