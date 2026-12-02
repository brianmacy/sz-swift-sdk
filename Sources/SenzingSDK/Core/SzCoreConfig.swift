#if canImport(Sz)
internal import Sz
#else
internal import CSenzing
#endif

/// The ``SzConfig`` over the native engine, mirroring the C# `SzCoreConfig`.
///
/// Holds the configuration definition in memory; each change loads it into a
/// native configuration handle, applies the change, exports the result and
/// closes the handle.
public final class SzCoreConfig: SzConfig {
    let state: EnvironmentState
    private let definition: Locked<String>

    init(state: EnvironmentState, definition: String) {
        self.state = state
        self.definition = Locked(definition)
    }

    public func export() throws(SzError) -> String {
        try state.execute { () throws(SzError) -> String in
            definition.withLock { $0 }
        }
    }

    public func getDataSourceRegistry() throws(SzError) -> String {
        try withHandle { (handle) throws(SzError) -> String in
            try Native.take(NativeV5.configGetDataSourceRegistry(handle))
        }
    }

    @discardableResult
    public func registerDataSource(_ dataSourceCode: String) throws(SzError) -> String {
        try withHandle(saving: true) { (handle) throws(SzError) -> String in
            try Native.take(NativeV5.configRegisterDataSource(handle, dataSourceCode))
        }
    }

    public func unregisterDataSource(_ dataSourceCode: String) throws(SzError) {
        try withHandle(saving: true) { (handle) throws(SzError) in
            try Native.check(NativeV5.configUnregisterDataSource(handle, dataSourceCode))
        }
    }

    /// Loads the definition into a native handle, runs `body`, optionally
    /// exports the changed definition, and always closes the handle.
    private func withHandle<T>(
        saving: Bool = false,
        _ body: (UInt64) throws(SzError) -> T
    ) throws(SzError) -> T {
        try state.execute { () throws(SzError) -> T in
            try definition.withLock { (current) throws(SzError) -> T in
                let handle = try NativeConfig.load(current)
                defer { NativeV5.configClose(handle) }
                let value = try body(handle)
                if saving {
                    current = try NativeConfig.export(handle)
                }
                return value
            }
        }
    }
}

/// Native configuration-handle helpers shared by the config types. Config
/// handles are process-level: they need the environment's runtime, not a
/// session.
enum NativeConfig {
    /// Loads a configuration definition into a new native handle.
    static func load(_ definition: String) throws(SzError) -> UInt64 {
        try Native.value(NativeV5.configLoad(definition))
    }

    /// Exports the definition held by a native handle.
    static func export(_ handle: UInt64) throws(SzError) -> String {
        try Native.take(NativeV5.configExport(handle))
    }

    /// Normalizes a definition: load it, export it, close the handle.
    static func roundTrip(_ definition: String) throws(SzError) -> String {
        let handle = try load(definition)
        defer { NativeV5.configClose(handle) }
        return try export(handle)
    }

    /// Creates the default template definition.
    static func template() throws(SzError) -> String {
        let handle = try Native.value(NativeV5.configCreate())
        defer { NativeV5.configClose(handle) }
        return try export(handle)
    }
}
