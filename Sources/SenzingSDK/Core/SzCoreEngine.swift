#if canImport(Sz)
internal import Sz
#else
internal import CSenzing
#endif

/// The ``SzEngine`` over the native engine, mirroring the C# `SzCoreEngine`.
///
/// Obtain it from ``SzCoreEnvironment/getEngine()``. Every call runs on the
/// environment's session.
public final class SzCoreEngine: SzEngine {
    let state: EnvironmentState
    let session: SzSessionHandle

    init(state: EnvironmentState, session: SzSessionHandle) {
        self.state = state
        self.session = session
    }

    /// Runs a native call that returns a string result.
    private func call(_ body: (SzSessionHandle) -> SzStringResult) throws(SzError) -> String {
        try state.execute { () throws(SzError) -> String in
            try Native.take(body(session))
        }
    }

    /// Runs a native call that builds its info document only with
    /// ``SzFlags/withInfo``: returns the document then, otherwise `nil`.
    private func call(
        withInfo flags: SzFlags, _ body: (SzSessionHandle) -> SzStringResult
    ) throws(SzError) -> String? {
        let info = try call(body)
        return flags.contains(.withInfo) ? info : nil
    }

    public func primeEngine() throws(SzError) {
        try state.execute { () throws(SzError) in
            try Native.check(SzEngine_primeEngine(session))
        }
    }

    public func getStats() throws(SzError) -> String {
        try call { SzEngine_getStats($0) }
    }

    @discardableResult
    public func addRecord(
        dataSourceCode: String, recordID: String, recordDefinition: String, flags: SzFlags
    )
        throws(SzError) -> String?
    {
        try call(withInfo: flags) {
            SzEngine_addRecord($0, dataSourceCode, recordID, recordDefinition, flags.rawValue)
        }
    }

    public func getRecordPreview(_ recordDefinition: String, flags: SzFlags) throws(SzError) -> String {
        try call { SzEngine_getRecordPreview($0, recordDefinition, flags.rawValue) }
    }

    @discardableResult
    public func deleteRecord(dataSourceCode: String, recordID: String, flags: SzFlags) throws(SzError) -> String? {
        try call(withInfo: flags) { SzEngine_deleteRecord($0, dataSourceCode, recordID, flags.rawValue) }
    }

    @discardableResult
    public func reevaluateRecord(
        dataSourceCode: String, recordID: String, flags: SzFlags
    ) throws(SzError)
        -> String?
    {
        try call(withInfo: flags) { SzEngine_reevaluateRecord($0, dataSourceCode, recordID, flags.rawValue) }
    }

    @discardableResult
    public func reevaluateEntity(_ entityID: Int64, flags: SzFlags) throws(SzError) -> String? {
        try call(withInfo: flags) { SzEngine_reevaluateEntity($0, entityID, flags.rawValue) }
    }

    public func searchByAttributes(
        _ attributes: String, searchProfile: String?, flags: SzFlags
    ) throws(SzError)
        -> String
    {
        // A nil (or empty) profile passes NULL: the engine's default profile.
        let profile = searchProfile.flatMap { $0.isEmpty ? nil : $0 }
        return try call { SzEngine_searchByAttributes($0, attributes, profile, flags.rawValue) }
    }

    public func whySearch(
        _ attributes: String, entityID: Int64, searchProfile: String?, flags: SzFlags
    )
        throws(SzError) -> String
    {
        let profile = searchProfile.flatMap { $0.isEmpty ? nil : $0 }
        return try call { SzEngine_whySearch($0, attributes, entityID, profile, flags.rawValue) }
    }

    public func getEntity(_ entityID: Int64, flags: SzFlags) throws(SzError) -> String {
        try call { SzEngine_getEntityByEntityID($0, entityID, flags.rawValue) }
    }

    public func getEntity(dataSourceCode: String, recordID: String, flags: SzFlags) throws(SzError) -> String {
        try call { SzEngine_getEntityByRecordID($0, dataSourceCode, recordID, flags.rawValue) }
    }

    public func getRecord(dataSourceCode: String, recordID: String, flags: SzFlags) throws(SzError) -> String {
        try call { SzEngine_getRecord($0, dataSourceCode, recordID, flags.rawValue) }
    }

    public func findInterestingEntities(_ entityID: Int64, flags: SzFlags) throws(SzError) -> String {
        try call { SzEngine_findInterestingEntitiesByEntityID($0, entityID, flags.rawValue) }
    }

    public func findInterestingEntities(
        dataSourceCode: String, recordID: String, flags: SzFlags
    )
        throws(SzError) -> String
    {
        try call { SzEngine_findInterestingEntitiesByRecordID($0, dataSourceCode, recordID, flags.rawValue) }
    }

    public func findPath(
        startEntityID: Int64,
        endEntityID: Int64,
        maxDegrees: Int,
        avoidEntityIDs: Set<Int64>,
        requiredDataSources: Set<String>,
        flags: SzFlags
    ) throws(SzError) -> String {
        // An empty set passes NULL: nothing to avoid, no source required.
        let avoid = avoidEntityIDs.isEmpty ? nil : JSONText.entityIDs(avoidEntityIDs)
        let required = requiredDataSources.isEmpty ? nil : JSONText.dataSources(requiredDataSources)
        return try call {
            SzEngine_findPathByEntityID(
                $0, startEntityID, endEntityID, Int64(maxDegrees), avoid, required, flags.rawValue)
        }
    }

    public func findPath(
        startDataSourceCode: String,
        startRecordID: String,
        endDataSourceCode: String,
        endRecordID: String,
        maxDegrees: Int,
        avoidRecordKeys: Set<SzRecordKey>,
        requiredDataSources: Set<String>,
        flags: SzFlags
    ) throws(SzError) -> String {
        let avoid = avoidRecordKeys.isEmpty ? nil : JSONText.recordKeys(avoidRecordKeys)
        let required = requiredDataSources.isEmpty ? nil : JSONText.dataSources(requiredDataSources)
        return try call {
            SzEngine_findPathByRecordID(
                $0, startDataSourceCode, startRecordID, endDataSourceCode, endRecordID, Int64(maxDegrees), avoid,
                required, flags.rawValue)
        }
    }

    public func findNetwork(
        entityIDs: Set<Int64>,
        maxDegrees: Int,
        buildOutDegrees: Int,
        buildOutMaxEntities: Int,
        flags: SzFlags
    ) throws(SzError) -> String {
        let entities = JSONText.entityIDs(entityIDs)
        return try call {
            SzEngine_findNetworkByEntityID(
                $0, entities, Int64(maxDegrees), Int64(buildOutDegrees), Int64(buildOutMaxEntities), flags.rawValue)
        }
    }

    public func findNetwork(
        recordKeys: Set<SzRecordKey>,
        maxDegrees: Int,
        buildOutDegrees: Int,
        buildOutMaxEntities: Int,
        flags: SzFlags
    ) throws(SzError) -> String {
        let records = JSONText.recordKeys(recordKeys)
        return try call {
            SzEngine_findNetworkByRecordID(
                $0, records, Int64(maxDegrees), Int64(buildOutDegrees), Int64(buildOutMaxEntities), flags.rawValue)
        }
    }

    public func whyRecordInEntity(
        dataSourceCode: String, recordID: String, flags: SzFlags
    ) throws(SzError)
        -> String
    {
        try call { SzEngine_whyRecordInEntity($0, dataSourceCode, recordID, flags.rawValue) }
    }

    public func whyRecords(
        dataSourceCode1: String,
        recordID1: String,
        dataSourceCode2: String,
        recordID2: String,
        flags: SzFlags
    ) throws(SzError) -> String {
        try call { SzEngine_whyRecords($0, dataSourceCode1, recordID1, dataSourceCode2, recordID2, flags.rawValue) }
    }

    public func whyEntities(entityID1: Int64, entityID2: Int64, flags: SzFlags) throws(SzError) -> String {
        try call { SzEngine_whyEntities($0, entityID1, entityID2, flags.rawValue) }
    }

    public func howEntity(_ entityID: Int64, flags: SzFlags) throws(SzError) -> String {
        try call { SzEngine_howEntity($0, entityID, flags.rawValue) }
    }

    public func getVirtualEntity(_ recordKeys: Set<SzRecordKey>, flags: SzFlags) throws(SzError) -> String {
        let records = JSONText.recordKeys(recordKeys)
        return try call { SzEngine_getVirtualEntity($0, records, flags.rawValue) }
    }

    public func exportJsonEntityReport(flags: SzFlags) throws(SzError) -> SzExportHandle {
        try state.execute { () throws(SzError) -> SzExportHandle in
            SzExportHandle(rawValue: try Native.value(SzEngine_exportJSONEntityReport(session, flags.rawValue)))
        }
    }

    public func exportCsvEntityReport(csvColumnList: String, flags: SzFlags) throws(SzError) -> SzExportHandle {
        try state.execute { () throws(SzError) -> SzExportHandle in
            SzExportHandle(
                rawValue: try Native.value(SzEngine_exportCSVEntityReport(session, csvColumnList, flags.rawValue)))
        }
    }

    public func fetchNext(_ exportHandle: SzExportHandle) throws(SzError) -> String? {
        let line = try call { SzEngine_fetchNext($0, exportHandle.rawValue) }
        return line.isEmpty ? nil : line
    }

    public func closeExportReport(_ exportHandle: SzExportHandle) throws(SzError) {
        try state.execute { () throws(SzError) in
            try Native.check(SzEngine_closeExportReport(session, exportHandle.rawValue))
        }
    }

    @discardableResult
    public func processRedoRecord(_ redoRecord: String, flags: SzFlags) throws(SzError) -> String? {
        try call(withInfo: flags) { SzEngine_processRedoRecord($0, redoRecord, flags.rawValue) }
    }

    public func getRedoRecord() throws(SzError) -> String? {
        let redo = try call { SzEngine_getRedoRecord($0) }
        return redo.isEmpty ? nil : redo
    }

    public func countRedoRecords() throws(SzError) -> Int64 {
        try state.execute { () throws(SzError) -> Int64 in
            try Native.value(SzEngine_countRedoRecords(session))
        }
    }
}
