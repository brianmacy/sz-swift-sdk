#if canImport(Sz)
internal import Sz
#else
internal import CSenzing
#endif

/// The ``SzConfigManager`` over the native engine, mirroring the C#
/// `SzCoreConfigManager`. The registry calls run on the environment's session.
public final class SzCoreConfigManager: SzConfigManager {
    let state: EnvironmentState
    let session: SzSessionHandle

    init(state: EnvironmentState, session: SzSessionHandle) {
        self.state = state
        self.session = session
    }

    public func createConfig() throws(SzError) -> any SzConfig {
        let definition = try state.execute { () throws(SzError) -> String in
            try NativeConfig.template()
        }
        return SzCoreConfig(state: state, definition: definition)
    }

    public func createConfig(configDefinition: String) throws(SzError) -> any SzConfig {
        let definition = try state.execute { () throws(SzError) -> String in
            try NativeConfig.roundTrip(configDefinition)
        }
        return SzCoreConfig(state: state, definition: definition)
    }

    public func createConfig(configID: Int64) throws(SzError) -> any SzConfig {
        let definition = try state.execute { () throws(SzError) -> String in
            try Native.take(SzConfigManager_getConfig(session, configID))
        }
        return SzCoreConfig(state: state, definition: definition)
    }

    public func registerConfig(configDefinition: String, configComment: String) throws(SzError) -> Int64 {
        try state.execute { () throws(SzError) -> Int64 in
            try Native.value(SzConfigManager_registerConfig(session, configDefinition, configComment))
        }
    }

    public func getConfigRegistry() throws(SzError) -> String {
        try state.execute { () throws(SzError) -> String in
            try Native.take(SzConfigManager_getConfigRegistry(session))
        }
    }

    public func getDefaultConfigID() throws(SzError) -> Int64 {
        try state.execute { () throws(SzError) -> Int64 in
            try Native.value(SzConfigManager_getDefaultConfigID(session))
        }
    }

    public func replaceDefaultConfigID(currentDefaultConfigID: Int64, newDefaultConfigID: Int64) throws(SzError) {
        try state.execute { () throws(SzError) in
            try Native.check(
                SzConfigManager_replaceDefaultConfigID(session, currentDefaultConfigID, newDefaultConfigID)
            )
        }
    }

    public func setDefaultConfigID(_ configID: Int64) throws(SzError) {
        try state.execute { () throws(SzError) in
            try Native.check(SzConfigManager_setDefaultConfigID(session, configID))
        }
    }

    public func setDefaultConfig(configDefinition: String, configComment: String) throws(SzError) -> Int64 {
        let configID = try registerConfig(configDefinition: configDefinition, configComment: configComment)
        try setDefaultConfigID(configID)
        return configID
    }
}
