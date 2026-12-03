/// Repository diagnostics, mirroring the C# `SzDiagnostic` interface.
public protocol SzDiagnostic: Sendable {
    /// Returns details about the repository as JSON: its `repositoryId`
    /// (what ``purgeRepository(expectedRepositoryID:)`` expects) and its
    /// `dataStores`.
    func getRepositoryInfo() throws(SzError) -> String

    /// Runs a write/read benchmark for `secondsToRun` seconds and returns the results as JSON.
    func checkRepositoryPerformance(secondsToRun: Int) throws(SzError) -> String

    /// Deletes every entity, record and redo record of the repository.
    ///
    /// The engine purges only the repository the caller names: pass the
    /// `repositoryId` from ``getRepositoryInfo()``. Another ID is refused
    /// (SENZ9825) before anything is deleted.
    ///
    /// - Warning: Irreversible. Intended for tests and demonstrations.
    func purgeRepository(expectedRepositoryID: String) throws(SzError)

    /// Returns the details of a feature as JSON (an unsupported, undocumented
    /// native function, kept for parity with the C# SDK).
    func getFeature(featureID: Int64) throws(SzError) -> String
}
