import Foundation

#if canImport(Sz)
internal import Sz
#else
internal import CSenzing
#endif

/// The ``SzEnvironment`` over the native Senzing engine, mirroring the C#
/// `SzCoreEnvironment`.
///
/// ```swift
/// let environment = try SzCoreEnvironment(
///     instanceName: "my-app",
///     settings: settingsJSON
/// )
/// defer { environment.destroy() }
/// let engine = try environment.getEngine()
/// ```
///
/// Only one environment may be active in a process at a time; destroy it (or
/// release it) before creating another. The environment and its subsystems
/// are `Sendable` and may be used from many threads.
public final class SzCoreEnvironment: SzEnvironment, @unchecked Sendable {
    /// The instance name used when none is given, as in the C# SDK.
    public static let defaultInstanceName = "Senzing Instance"
    /// The settings used when none are given, as in the C# SDK.
    public static let defaultSettings = "{ }"

    /// The instance name the native subsystems are initialized with.
    public let instanceName: String
    /// The settings JSON (`SENZING_ENGINE_CONFIGURATION_JSON`).
    public let settings: String
    /// Whether verbose native logging is enabled.
    public let verboseLogging: Bool

    let state: EnvironmentState
    private let subsystems = Locked(Subsystems())

    /// The native tiers this environment has started, and the subsystems
    /// created over them.
    private struct Subsystems {
        /// Whether `SzEnvironment_init` succeeded.
        var environmentInitialized = false
        /// The one session (`SzSession_open`), once opened.
        var session: SzSessionHandle?
        var product: SzCoreProduct?
        var engine: SzCoreEngine?
        var configManager: SzCoreConfigManager?
        var diagnostic: SzCoreDiagnostic?
    }

    private struct ActiveInstance {
        let identifier: ObjectIdentifier
        weak var environment: SzCoreEnvironment?
    }

    /// Tracks the one active environment in the process.
    private static let activeInstance = Locked<ActiveInstance?>(nil)

    /// Creates an environment. The native tiers start lazily: the process
    /// runtime (`SzEnvironment_init`) on the first `get...` accessor, and the
    /// environment's one session (`SzSession_open`, on the repository the
    /// settings name) on the first call that needs a repository: the engine,
    /// config manager, diagnostic and ``getActiveConfigID()``.
    ///
    /// - Parameters:
    ///   - instanceName: A name that identifies this process in native logs;
    ///     also the session's name. Blank means ``defaultInstanceName``.
    ///   - settings: The engine settings JSON. Blank means ``defaultSettings``.
    ///     The SDK splits it by group: the runtime groups (`PIPELINE`, ...)
    ///     initialize the process runtime, the session groups (`SQL`,
    ///     `HYBRID`, `DATA_ENCRYPTION`, `ER`, `LDR`, `STORE` and the clusters
    ///     `HYBRID` names) open the session. The runtime groups are fixed for
    ///     the life of the process: a later environment with other runtime
    ///     groups fails (SENZ9814).
    ///   - verboseLogging: Whether to enable verbose native logging.
    ///   - configID: A registered configuration to use instead of the
    ///     repository's default configuration.
    /// - Throws: ``SzErrorKind/general`` if another environment is active.
    public init(
        instanceName: String = SzCoreEnvironment.defaultInstanceName,
        settings: String = SzCoreEnvironment.defaultSettings,
        verboseLogging: Bool = false,
        configID: Int64? = nil
    ) throws(SzError) {
        self.instanceName = Self.normalize(instanceName, fallback: Self.defaultInstanceName)
        self.settings = Self.normalize(settings, fallback: Self.defaultSettings)
        self.verboseLogging = verboseLogging
        self.state = EnvironmentState(configID: configID)
        let instance = ActiveInstance(identifier: ObjectIdentifier(self), environment: self)
        try Self.activeInstance.withLock { (active) throws(SzError) in
            if active != nil {
                throw SzError(
                    .general,
                    message: "Only one active SzEnvironment is permitted per process; "
                        + "destroy the existing instance first."
                )
            }
            active = instance
        }
    }

    deinit {
        destroy()
    }

    /// Returns a builder, mirroring C# `SzCoreEnvironment.NewBuilder()`.
    public static func newBuilder() -> Builder {
        Builder()
    }

    /// Returns the active environment, if any (C# `GetActiveInstance`).
    ///
    /// Returns `nil` once the active environment is destroyed or released.
    /// While a ``destroy()`` is in progress, waits for it to finish and then
    /// returns `nil`, as the official SDKs do.
    public static func getActiveInstance() -> SzCoreEnvironment? {
        guard let environment = activeInstance.withLock({ $0?.environment }) else {
            return nil
        }
        if environment.state.isDestroyBegun {
            environment.state.waitForDestroy()
            return nil
        }
        return environment
    }

    /// The configuration the subsystems use: the ID given at creation or to
    /// ``reinitialize(configID:)``, or `nil` for the repository default.
    public var configID: Int64? {
        state.configID
    }

    public func getProduct() throws(SzError) -> any SzProduct {
        try initializeOnce(\.product) { (cache) throws(SzError) in
            try startEnvironment(&cache)
            return SzCoreProduct(state: state)
        }
    }

    public func getEngine() throws(SzError) -> any SzEngine {
        try initializeOnce(\.engine) { (cache) throws(SzError) in
            SzCoreEngine(state: state, session: try openSession(&cache))
        }
    }

    public func getConfigManager() throws(SzError) -> any SzConfigManager {
        try initializeOnce(\.configManager) { (cache) throws(SzError) in
            SzCoreConfigManager(state: state, session: try openSession(&cache))
        }
    }

    public func getDiagnostic() throws(SzError) -> any SzDiagnostic {
        try initializeOnce(\.diagnostic) { (cache) throws(SzError) in
            SzCoreDiagnostic(state: state, session: try openSession(&cache))
        }
    }

    public func getLogging() -> any SzLogging {
        SzCoreLogging.getInstance()
    }

    public func getActiveConfigID() throws(SzError) -> Int64 {
        try state.execute { () throws(SzError) -> Int64 in
            let session = try subsystems.withLock { (cache) throws(SzError) in try openSession(&cache) }
            var configID: Int64 = 0
            try Native.check(SzSession_getActiveConfigID(session, &configID))
            return configID
        }
    }

    public func reinitialize(configID: Int64) throws(SzError) {
        try state.execute { () throws(SzError) in
            try subsystems.withLock { (cache) throws(SzError) in
                if let session = cache.session {
                    try Native.check(SzSession_reinit(session, configID))
                }
                // Recorded only on success; a session opened later uses it.
                state.configID = configID
            }
        }
    }

    public func destroy() {
        // Captures no `self`: destroy() also runs from deinit, and may be
        // deferred to the end of an SDK call (see EnvironmentState.destroy).
        let subsystems = self.subsystems
        let identifier = ObjectIdentifier(self)
        state.destroy {
            subsystems.withLock { cache in
                // No call is in flight (destroy holds the exclusive lock), so
                // the close drains nothing; SzEnvironment_destroy would close
                // the session as well.
                if let session = cache.session {
                    SzSession_close(session)
                }
                if cache.environmentInitialized {
                    SzEnvironment_destroy()
                }
                cache = Subsystems()
            }
            Self.activeInstance.withLock { active in
                if active?.identifier == identifier {
                    active = nil
                }
            }
        }
    }

    public var isDestroyed: Bool {
        state.isDestroyed
    }

    private var verboseFlag: Int64 {
        verboseLogging ? 1 : 0
    }

    /// Initializes the process runtime (the runtime groups of ``settings``)
    /// unless this environment already did.
    private func startEnvironment(_ cache: inout Subsystems) throws(SzError) {
        if cache.environmentInitialized {
            return
        }
        let runtime = SettingsTiers(splitting: settings).runtime
        try Native.check(SzEnvironment_init(instanceName, runtime, verboseFlag))
        cache.environmentInitialized = true
    }

    /// Returns the environment's session, opening it (on the session groups
    /// of ``settings`` and ``configID``) on first use.
    private func openSession(_ cache: inout Subsystems) throws(SzError) -> SzSessionHandle {
        if let session = cache.session {
            return session
        }
        try startEnvironment(&cache)
        let sessionSettings = SettingsTiers(splitting: settings).session
        var session: SzSessionHandle = 0
        let returnCode =
            if let configID = state.configID {
                SzSession_openWithConfigID(instanceName, sessionSettings, configID, &session)
            } else {
                SzSession_open(instanceName, sessionSettings, &session)
            }
        try Native.check(returnCode)
        cache.session = session
        return session
    }

    /// Returns the cached subsystem, creating it on first use. Runs under the
    /// environment's shared lock, so ``destroy()`` cannot interleave.
    private func initializeOnce<T>(
        _ slot: WritableKeyPath<Subsystems, T?>,
        _ create: (inout Subsystems) throws(SzError) -> T
    ) throws(SzError) -> T {
        try state.execute { () throws(SzError) -> T in
            try subsystems.withLock { (cache) throws(SzError) -> T in
                if let existing = cache[keyPath: slot] {
                    return existing
                }
                let created = try create(&cache)
                cache[keyPath: slot] = created
                return created
            }
        }
    }

    private static func normalize(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}

extension SzCoreEnvironment {
    /// A builder for ``SzCoreEnvironment``, mirroring the C# builder.
    ///
    /// ```swift
    /// let environment = try SzCoreEnvironment.newBuilder()
    ///     .instanceName("my-app")
    ///     .settings(settingsJSON)
    ///     .verboseLogging(false)
    ///     .build()
    /// ```
    public struct Builder: Sendable {
        private var instanceNameValue = SzCoreEnvironment.defaultInstanceName
        private var settingsValue = SzCoreEnvironment.defaultSettings
        private var verboseLoggingValue = false
        private var configIDValue: Int64?

        public init() {}

        /// Sets the instance name.
        public func instanceName(_ instanceName: String) -> Builder {
            var copy = self
            copy.instanceNameValue = instanceName
            return copy
        }

        /// Sets the engine settings JSON.
        public func settings(_ settings: String) -> Builder {
            var copy = self
            copy.settingsValue = settings
            return copy
        }

        /// Enables or disables verbose native logging.
        public func verboseLogging(_ verboseLogging: Bool) -> Builder {
            var copy = self
            copy.verboseLoggingValue = verboseLogging
            return copy
        }

        /// Pins a registered configuration instead of the repository default.
        public func configID(_ configID: Int64?) -> Builder {
            var copy = self
            copy.configIDValue = configID
            return copy
        }

        /// Creates the environment.
        public func build() throws(SzError) -> SzCoreEnvironment {
            try SzCoreEnvironment(
                instanceName: instanceNameValue,
                settings: settingsValue,
                verboseLogging: verboseLoggingValue,
                configID: configIDValue
            )
        }
    }
}
