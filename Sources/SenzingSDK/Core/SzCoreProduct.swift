#if canImport(Sz)
internal import Sz
#else
internal import CSenzing
#endif

/// The ``SzProduct`` over the native engine, mirroring the C# `SzCoreProduct`.
public final class SzCoreProduct: SzProduct {
    let state: EnvironmentState

    init(state: EnvironmentState) {
        self.state = state
    }

    public func getLicense() throws(SzError) -> String {
        try state.execute { () throws(SzError) -> String in
            try Native.take(NativeV5.productGetLicense())
        }
    }

    public func getVersion() throws(SzError) -> String {
        try state.execute { () throws(SzError) -> String in
            try Native.take(NativeV5.productGetVersion())
        }
    }
}
