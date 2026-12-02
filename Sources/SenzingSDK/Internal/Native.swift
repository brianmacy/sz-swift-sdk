#if canImport(Sz)
internal import Sz
#else
internal import CSenzing
#endif

/// Helpers for calling the Senzing v5 C API.
///
/// Every v5 function reports a failure through one thread-local last
/// exception (`SzEnvironment_getLastException`), so an error must be read on
/// the thread that made the failing call: every helper here runs synchronously
/// right after the native call.
enum Native {
    /// Size of the buffer used to read a native error message.
    static let exceptionBufferSize = 4096

    /// Reads and clears this thread's last native error.
    static func lastError() -> SzError {
        var buffer = [CChar](repeating: 0, count: exceptionBufferSize)
        let errorCode = SzEnvironment_getLastExceptionCode()
        let copied = SzEnvironment_getLastException(&buffer, buffer.count)
        SzEnvironment_clearLastException()
        let message = copied > 0 ? string(from: buffer) : ""
        return SzError(errorCode: errorCode, message: message)
    }

    /// Throws the last native error when `returnCode` is non-zero.
    static func check(_ returnCode: Int64) throws(SzError) {
        if returnCode != 0 {
            throw lastError()
        }
    }

    /// Takes ownership of a string result: frees its response with
    /// `SzHelper_free` (also on failure) and returns its text, or throws the
    /// native error when the return code is non-zero.
    static func take(_ result: SzStringResult) throws(SzError) -> String {
        try take(result.response, result.returnCode)
    }

    /// Takes ownership of a response buffer and its return code (see
    /// ``take(_:)``).
    static func take(_ response: UnsafeMutablePointer<CChar>?, _ returnCode: Int64) throws(SzError) -> String {
        defer {
            if let response {
                SzHelper_free(response)
            }
        }
        try check(returnCode)
        guard let response else {
            return ""
        }
        return String(cString: response)
    }

    /// Returns an integer result's value, or throws the native error.
    static func value(_ result: SzInt64Result) throws(SzError) -> Int64 {
        try value(result.response, result.returnCode)
    }

    /// Returns a handle result's value, or throws the native error.
    static func value(_ result: SzHandleResult) throws(SzError) -> UInt64 {
        try value(result.response, result.returnCode)
    }

    /// Returns a result's value when its return code is zero, or throws the
    /// native error.
    static func value<T>(_ response: T, _ returnCode: Int64) throws(SzError) -> T {
        try check(returnCode)
        return response
    }

    /// Reads the text before the first NUL (or the whole buffer when it has none).
    static func string(from buffer: [CChar]) -> String {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// The transitional `_V5` functions of the C API.
///
/// While the v4 namesakes are still exported, the v5 forms of the config,
/// diagnostic and product functions carry a `_V5` suffix. This is the only
/// place that names them, so dropping the suffix is a change here alone.
enum NativeV5 {
    // MARK: Config (process-level, libSzConfig.h)

    static func configCreate() -> SzHandleResult { SzConfig_create_V5() }

    static func configLoad(_ definition: String) -> SzHandleResult { SzConfig_load_V5(definition) }

    static func configExport(_ handle: UInt64) -> SzStringResult { SzConfig_export_V5(handle) }

    /// Closes a config handle. Its result is discardable: the SDK closes only
    /// handles it has just loaded, which fails only for an invalid handle.
    @discardableResult
    static func configClose(_ handle: UInt64) -> Int64 { SzConfig_close_V5(handle) }

    static func configGetDataSourceRegistry(_ handle: UInt64) -> SzStringResult {
        SzConfig_getDataSourceRegistry_V5(handle)
    }

    static func configRegisterDataSource(_ handle: UInt64, _ code: String) -> SzStringResult {
        SzConfig_registerDataSource_V5(handle, code)
    }

    static func configUnregisterDataSource(_ handle: UInt64, _ code: String) -> Int64 {
        SzConfig_unregisterDataSource_V5(handle, code)
    }

    // MARK: Diagnostic (session, libSzDiagnostic.h)

    static func diagnosticGetRepositoryInfo(_ session: SzSessionHandle) -> SzStringResult {
        SzDiagnostic_getRepositoryInfo_V5(session)
    }

    static func diagnosticCheckRepositoryPerformance(_ session: SzSessionHandle, _ seconds: Int64) -> SzStringResult {
        SzDiagnostic_checkRepositoryPerformance_V5(session, seconds)
    }

    static func diagnosticGetFeature(_ session: SzSessionHandle, _ featureID: Int64) -> SzStringResult {
        SzDiagnostic_getFeature_V5(session, featureID)
    }

    static func diagnosticPurgeRepository(_ session: SzSessionHandle, _ expectedRepositoryID: String) -> Int64 {
        SzDiagnostic_purgeRepository_V5(session, expectedRepositoryID)
    }

    // MARK: Product (process-level, libSzProduct.h)

    static func productGetLicense() -> SzStringResult { SzProduct_getLicense_V5() }

    static func productGetVersion() -> SzStringResult { SzProduct_getVersion_V5() }
}
