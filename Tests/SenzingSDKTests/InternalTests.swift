import Foundation
import Testing

@testable import SenzingSDK

@Suite("Internal helpers")
struct InternalTests {
    @Test("test_JSON text quoting escapes control and special characters")
    func test_quote() throws {
        let raw = "a\"b\\c\u{08}\u{0C}\n\r\t\u{01}é"
        let quoted = JSONText.quote(raw)
        #expect(quoted == "\"a\\\"b\\\\c\\b\\f\\n\\r\\t\\u0001é\"")
        let decoded = try JSONSerialization.jsonObject(with: Data(quoted.utf8), options: .fragmentsAllowed)
        #expect(decoded as? String == raw)
    }

    @Test("test_JSON documents for the native parameters")
    func test_documents() {
        #expect(JSONText.entityIDs([3, 1]) == #"{"ENTITIES":[{"ENTITY_ID":1},{"ENTITY_ID":3}]}"#)
        #expect(JSONText.entityIDs([]) == #"{"ENTITIES":[]}"#)
        #expect(
            JSONText.recordKeys([.of("B", "2"), .of("A", "1")])
                == #"{"RECORDS":[{"DATA_SOURCE":"A","RECORD_ID":"1"},{"DATA_SOURCE":"B","RECORD_ID":"2"}]}"#
        )
        #expect(JSONText.dataSources(["W", "C"]) == #"{"DATA_SOURCES":["C","W"]}"#)
    }

    @Test("test_config comments follow the C# rules")
    func test_configComment() {
        func definition(_ codes: [String]) -> String {
            let items = codes.map { #"{"DSRC_ID":1,"DSRC_CODE":"\#($0)"}"# }.joined(separator: ",")
            return #"{"G2_CONFIG":{"CFG_DSRC":[\#(items)]}}"#
        }
        #expect(
            ConfigComment.make(from: definition(["TEST", "SEARCH", "CUSTOMERS", "WATCHLIST"]))
                == "Data Sources: CUSTOMERS, WATCHLIST")
        #expect(ConfigComment.make(from: definition([])) == "Data Sources: [ NONE ]")
        #expect(ConfigComment.make(from: definition(["SEARCH", "TEST"])) == "Data Sources: [ ONLY DEFAULT ]")
        #expect(ConfigComment.make(from: definition(["TEST"])) == "Data Sources: [ SOME DEFAULT (TEST) ]")
        #expect(ConfigComment.make(from: "not json").isEmpty)
    }

    @Test("test_every runtime error category is a known SzErrorKind with the same parent")
    func test_runtimeCategories() {
        let parents = ErrorCategories.parents
        #expect(parents["SzError"] != nil, "the runtime lists the root category")
        for (name, parent) in parents {
            let kind = SzErrorKind(rawValue: name)
            #expect(kind != nil, "unknown category \(name)")
            #expect(kind?.parent?.rawValue == parent, "parent of \(name)")
            #expect(ErrorCategories.kind(forCategory: name, parents: parents) == kind)
        }
    }

    @Test("test_an unknown category maps to its nearest known ancestor")
    func test_categoryWalk() {
        let parents: [String: String?] = [
            "SzError": nil, "SzRetryableError": "SzError", "SzFutureError": "SzFutureParentError",
            "SzFutureParentError": "SzRetryableError", "SzLoopAError": "SzLoopBError", "SzLoopBError": "SzLoopAError",
        ]
        #expect(ErrorCategories.kind(forCategory: "SzFutureError", parents: parents) == .retryable)
        #expect(ErrorCategories.kind(forCategory: "SzOrphanError", parents: parents) == .general)
        #expect(ErrorCategories.kind(forCategory: "SzLoopAError", parents: parents) == .general)
        #expect(ErrorCategories.parse("not json").isEmpty)
        #expect(
            ErrorCategories.parse(#"{"categories":[{"name":"A","parent":null},{"parent":"A"}]}"#) == ["A": nil])
    }

    @Test("test_settings split into the runtime and session tiers")
    func test_settingsTiers() {
        let settings = """
            {"PIPELINE":{"CONFIGPATH":"/c"},"SQL":{"CONNECTION":"sqlite3://na:na@/db","DEFAULT_HYBRID_CLUSTER":"C2"},\
            "HYBRID":{"NAME_KEY":"C1"},"C1":{"DB_1":"x"},"C2":{"DB_1":"y"},"ldr":{"A":"1"},"FEATURES":{"B":"2"}}
            """
        let tiers = SettingsTiers(splitting: settings)
        #expect(tiers.runtime == #"{"FEATURES":{"B":"2"},"PIPELINE":{"CONFIGPATH":"/c"}}"#)
        #expect(
            tiers.session
                == #"{"C1":{"DB_1":"x"},"C2":{"DB_1":"y"},"HYBRID":{"NAME_KEY":"C1"},"ldr":{"A":"1"},"#
                + #""SQL":{"CONNECTION":"sqlite3://na:na@/db","DEFAULT_HYBRID_CLUSTER":"C2"}}"#
        )
        // Not a JSON object: all to the runtime, which reports the error.
        let invalid = SettingsTiers(splitting: "not json")
        #expect(invalid.runtime == "not json" && invalid.session == "{}")
        // A non-object group value is not a cluster map.
        #expect(SettingsTiers(splitting: #"{"SQL":"x"}"#).session == #"{"SQL":"x"}"#)
    }

    @Test("test_JSON conversion errors are json kind")
    func test_jsonErrors() {
        do {
            _ = try SzJSON.decode(SzEntityResponse.self, from: "{}")
            Issue.record("expected a decoding error")
        } catch {
            #expect(error.kind == .json)
        }
        do {
            _ = try SzJSON.encode(Double.nan)
            Issue.record("expected an encoding error")
        } catch {
            #expect(error.kind == .json)
        }
    }

    @Test("test_native result validation")
    func test_nativeResults() throws {
        // With no pending native error, the last error is empty and general.
        let error = Native.lastError()
        #expect(error.kind == .general)
        #expect(error.message.isEmpty)
        #expect(try Native.take(nil, 0) == "")
        #expect(try Native.value(Int64(5), 0) == 5)
        expectNativeFailure { () throws(SzError) in _ = try Native.take(nil, -2) }
        expectNativeFailure { () throws(SzError) in _ = try Native.value(UInt64(0), -2) }
        let missing = try SzJSON.decode(SzWithInfoResponse.self, from: nil as String?)
        #expect(missing.affectedEntities.isEmpty)
    }

    private func expectNativeFailure(_ body: () throws(SzError) -> Void) {
        do {
            try body()
            Issue.record("expected a failed native result to throw")
        } catch {
            #expect(error.kind == .general)
        }
    }

    @Test("test_models tolerate absent optional sections")
    func test_modelDefaults() throws {
        #expect(try SzJSON.decode(SzSearchResponse.self, from: "{}").resolvedEntities.isEmpty)
        let why = try SzJSON.decode(SzWhyResponse.self, from: "{}")
        #expect(why.whyResults.isEmpty && why.entities.isEmpty)
        let info = try SzJSON.decode(SzWithInfoResponse.self, from: "{}")
        #expect(info.dataSourceCode == nil && info.affectedEntities.isEmpty)
        #expect(SzRecordKey.of("CUSTOMERS", "1001").description == "CUSTOMERS:1001")
        let key = try SzJSON.decode(SzRecordKey.self, from: #"{"DATA_SOURCE":"A","RECORD_ID":"1"}"#)
        #expect(key == SzRecordKey(dataSourceCode: "A", recordID: "1"))
        #expect(try SzJSON.encode(key) == #"{"DATA_SOURCE":"A","RECORD_ID":"1"}"#)
    }

    @Test("test_reading a native message buffer")
    func test_bufferString() {
        #expect(Native.string(from: [72, 105, 0, 88]) == "Hi")
        #expect(Native.string(from: []) == "")
        #expect(Native.string(from: [79, 75]) == "OK")
    }
}
