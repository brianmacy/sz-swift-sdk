/// The entry point and lifecycle owner of the Senzing subsystems, mirroring
/// the C# `SzEnvironment` interface.
///
/// Each `get...` accessor lazily starts what it needs (the process runtime,
/// and for the engine, config manager and diagnostic the environment's one
/// session on its repository) and returns the same instance on later calls. After ``destroy()`` every subsystem
/// method throws ``SzErrorKind/environmentDestroyed``.
///
/// ``SzCoreEnvironment`` is the implementation over the native engine.
public protocol SzEnvironment: AnyObject, Sendable {
    /// Returns the product subsystem (version and license information).
    func getProduct() throws(SzError) -> any SzProduct

    /// Returns the engine subsystem (records, entities, search, why/how).
    func getEngine() throws(SzError) -> any SzEngine

    /// Returns the configuration manager subsystem.
    func getConfigManager() throws(SzError) -> any SzConfigManager

    /// Returns the diagnostic subsystem.
    func getDiagnostic() throws(SzError) -> any SzDiagnostic

    /// Returns the process-wide logging controls.
    ///
    /// Logging is not tied to the environment's lifetime: it works before the
    /// first subsystem is initialized and after ``destroy()``, so log
    /// callbacks can be installed before the engine starts.
    func getLogging() -> any SzLogging

    /// Returns the ID of the configuration the session is running.
    func getActiveConfigID() throws(SzError) -> Int64

    /// Switches the session to another registered configuration; before the
    /// session is open, records it for the session to open with.
    func reinitialize(configID: Int64) throws(SzError)

    /// Destroys the environment and its subsystems. Idempotent.
    ///
    /// Waits for in-flight calls to finish; later calls throw
    /// ``SzErrorKind/environmentDestroyed``.
    func destroy()

    /// Whether ``destroy()`` has been called.
    var isDestroyed: Bool { get }
}
