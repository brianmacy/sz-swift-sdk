#if canImport(Sz)
internal import Sz
#else
internal import CSenzing
#endif

/// The ``SzDiagnostic`` over the native engine, mirroring the C# `SzCoreDiagnostic`.
///
/// Every call runs on the environment's session.
public final class SzCoreDiagnostic: SzDiagnostic {
    let state: EnvironmentState
    let session: SzSessionHandle

    init(state: EnvironmentState, session: SzSessionHandle) {
        self.state = state
        self.session = session
    }

    public func getRepositoryInfo() throws(SzError) -> String {
        try state.execute { () throws(SzError) -> String in
            try Native.take(NativeV5.diagnosticGetRepositoryInfo(session))
        }
    }

    public func checkRepositoryPerformance(secondsToRun: Int) throws(SzError) -> String {
        try state.execute { () throws(SzError) -> String in
            try Native.take(NativeV5.diagnosticCheckRepositoryPerformance(session, Int64(secondsToRun)))
        }
    }

    public func purgeRepository(expectedRepositoryID: String) throws(SzError) {
        try state.execute { () throws(SzError) in
            try Native.check(NativeV5.diagnosticPurgeRepository(session, expectedRepositoryID))
        }
    }

    public func getFeature(featureID: Int64) throws(SzError) -> String {
        try state.execute { () throws(SzError) -> String in
            try Native.take(NativeV5.diagnosticGetFeature(session, featureID))
        }
    }
}
