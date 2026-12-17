import CSenzing
import Foundation
import SenzingTestSupport
import Synchronization
import Testing

@testable import SenzingSDK

/// The SDK's record: the v5 `libSzLogging.h` also declares a C `SzLogRecord`,
/// visible here through `import CSenzing`.
typealias SzLogRecord = SenzingSDK.SzLogRecord
/// The SDK's callback type (`libSzLogging.h` declares a C `SzLogCallback`).
typealias SzLogCallback = SenzingSDK.SzLogCallback

/// A thread-safe sink of the records a callback receives.
final class LogCollector: Sendable {
    private let storage = Mutex<[SzLogRecord]>([])

    var records: [SzLogRecord] {
        storage.withLock { $0 }
    }

    func add(_ record: SzLogRecord) {
        storage.withLock { $0.append(record) }
    }

    func matching(_ marker: String) -> [SzLogRecord] {
        records.filter { $0.message.contains(marker) }
    }
}

/// Process-wide logging state for one test, against the real native
/// `libSzLogging` (no mocks).
///
/// Logging is process-global, so the default output is silenced on entry and
/// stderr, the legacy format and ERROR (what initialization applies) are
/// restored on exit.
final class LoggingFixture {
    let directory: URL
    /// A regular file: any path beneath it cannot be opened.
    private let blocker: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sz-swift-sdk-logging-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        blocker = directory.appendingPathComponent("blocker")
        try Data("blocker".utf8).write(to: blocker)
        try SzLogging.setDefaultOutput(.null)
        try SzLogging.setDefaultLogLevel(.error)
    }

    deinit {
        try? SzLogging.setDefaultOutput(.stderr)
        try? SzLogging.setDefaultFormat(.legacy)
        try? SzLogging.setDefaultLogLevel(.error)
        try? FileManager.default.removeItem(at: directory)
    }

    /// A path that cannot be opened, naming `marker`.
    func unopenablePath(_ marker: String) -> String {
        blocker.appendingPathComponent("\(marker).log").path
    }

    /// Makes native log an ERROR that names `marker`, on the calling thread.
    ///
    /// Native `SzLogging_setDefaultOutput` with a file it cannot open logs the
    /// failure (an ERROR naming the path), keeps the previous output and
    /// returns -2.
    func emitError(_ marker: String) {
        _ = SzLogging_setDefaultOutput(SzLogOutputType.file.rawValue, unopenablePath(marker))
    }

    func readFile(_ path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }

    /// ``emitError(_:)`` on a new OS thread, waiting for it.
    func emitErrorOnAnotherThread(_ marker: String) {
        let path = unopenablePath(marker)
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            _ = SzLogging_setDefaultOutput(SzLogOutputType.file.rawValue, path)
            done.signal()
        }
        thread.start()
        done.wait()
    }
}

/// Set once the closure that owns it has been released.
final class ReleaseFlag: Sendable {
    private let flag = Atomic(false)

    var isReleased: Bool {
        flag.load(ordering: .acquiring)
    }

    /// `body`, as a callback whose release sets this flag.
    func tracking(_ body: @escaping SzLogCallback = { _ in }) -> SzLogCallback {
        let sentinel = Sentinel(self)
        return { record in withExtendedLifetime(sentinel) { body(record) } }
    }

    private final class Sentinel: Sendable {
        let owner: ReleaseFlag

        init(_ owner: ReleaseFlag) {
            self.owner = owner
        }

        deinit {
            owner.flag.store(true, ordering: .releasing)
        }
    }
}

extension EngineTests {
    @Suite("SzLogging")
    struct SzLoggingTests {
        @Test("test_levels parse and print their canonical names")
        func test_levels() throws {
            for level in SzLogLevel.allCases {
                #expect(try SzLogLevel(parsing: level.description) == level)
                #expect(try SzLogLevel(parsing: " \(level.description.lowercased())\n") == level)
            }
            #expect(
                SzLogLevel.allCases.map(\.description) == [
                    "TRACE", "DEBUG", "INFO", "WARN", "ERROR", "CRITICAL", "OFF",
                ])
            #expect(try SzLogLevel(parsing: "Warning") == .warn)
            #expect(SzLogLevel.trace < .debug && SzLogLevel.critical < .off)
            #expect(SzLogLevel.allCases.sorted() == SzLogLevel.allCases)
            #expect(SzLogLevel.allCases.map(\.rawValue) == Array(0...6))
            let error = expectSzError(.badInput) { _ = try SzLogLevel(parsing: "LOUD") }
            #expect(error?.message.contains("LOUD") == true)
        }

        @Test("test_formats parse and print their canonical names")
        func test_formats() throws {
            for format in SzLogFormat.allCases {
                #expect(try SzLogFormat(parsing: format.description.lowercased()) == format)
            }
            #expect(SzLogFormat.allCases.map(\.description) == ["LEGACY", "JSONL", "BARE", "DEFAULT"])
            #expect(try SzLogFormat(parsing: " json ") == .jsonl)
            #expect(SzLogFormat.allCases.map(\.rawValue) == Array(0...3))
            #expect(SzLogOutputType.allCases.map(\.rawValue) == Array(0...5))
            expectSzError(.badInput) { _ = try SzLogFormat(parsing: "XML") }
        }

        @Test("test_valueTypes: options, outputs and records")
        func test_valueTypes() {
            let options = SzLogCallbackOptions(minLevel: .warn)
            #expect(options.format == .bare)
            #expect(options.withFormat(.jsonl) == SzLogCallbackOptions(minLevel: .warn, format: .jsonl))
            #expect(options.format == .bare)

            #expect(SzLogOutput.stderr.outputType == .stderr && SzLogOutput.stderr.path == nil)
            #expect(SzLogOutput.stdout.outputType == .stdout)
            #expect(SzLogOutput.null.outputType == .null && SzLogOutput.null.path == nil)
            #expect(SzLogOutput.file("/x/y.log").outputType == .file)
            #expect(SzLogOutput.file("/x/y.log").path == "/x/y.log")
            #expect(SzLogOutput.appendFile("/x/y.log").outputType == .fileAppend)
            #expect(SzLogOutput.appendFile("/x/y.log").path == "/x/y.log")
            #expect(SzLogOutput.file("/x/y.log") != SzLogOutput.appendFile("/x/y.log"))
            #expect(SzLogOutput.callback.outputType == .callback && SzLogOutput.callback.path == nil)

            let record = SzLogRecord(level: .info, rawModule: "a:b:82eb15f5", message: "hello")
            #expect(record.module == "a:b" && record.threadHash == "82eb15f5")
            #expect(record.rawModule == "a:b:82eb15f5" && record.message == "hello" && record.level == .info)
            #expect(record.timestampNs == nil && record.timestamp == nil && record.threadID == nil)
            #expect(record.session == nil)
            let bare = SzLogRecord(level: .info, rawModule: "solo", message: "")
            #expect(bare.module == "solo" && bare.threadHash.isEmpty)
            let full = SzLogRecord(
                level: .warn, rawModule: "m", message: "x", timestampNs: 1_500_000_000, threadID: 7, session: "s")
            #expect(full.timestamp == Date(timeIntervalSince1970: 1.5))
            #expect(full.threadID == 7 && full.session == "s")
        }

        @Test("test_independentOfEnvironment: no environment needed, and no ordering with one")
        func test_independentOfEnvironment() throws {
            let fixture = try LoggingFixture()
            let repository = try TestRepository()
            defer { repository.remove() }

            // Before any environment exists.
            let before = LogCollector()
            let registeredBefore = try SzLogging.registerCallback(minLevel: .error, before.add)
            try SzLogging.setDefaultLogLevel(.warn)
            #expect(try SzLogging.getEffectiveLogLevel() == .warn)

            // During an environment's life.
            let environment = try SzCoreEnvironment(
                instanceName: "logging-independent", settings: repository.settings)
            _ = try environment.getProduct()
            let during = LogCollector()
            let registeredDuring = try SzLogging.registerCallback(minLevel: .error, during.add)
            fixture.emitError("independent-alive")
            registeredBefore.unregister()  // released while the environment lives

            // After it is destroyed: the registration outlives it.
            environment.destroy()
            fixture.emitError("independent-destroyed")
            #expect(registeredDuring.isRegistered)
            registeredDuring.unregister()
            try SzLogging.setDefaultLogLevel(.error)

            #expect(before.matching("independent-alive").count == 1)
            #expect(before.matching("independent-destroyed").isEmpty)
            #expect(during.matching("independent-alive").count == 1)
            #expect(during.matching("independent-destroyed").count == 1)
        }

        @Test("test_registerCallback receives native messages in the bare format")
        func test_registerCallback() throws {
            let fixture = try LoggingFixture()
            let collector = LogCollector()
            let registration = try SzLogging.registerCallback(minLevel: .error, collector.add)
            let start = Date()
            fixture.emitError("register-bare")
            fixture.emitError("register-again")
            registration.unregister()

            let records = collector.matching("register-bare")
            try #require(records.count == 1)
            let record = records[0]
            #expect(record.level == .error)
            #expect(!record.module.isEmpty && !record.threadHash.isEmpty)
            #expect(record.rawModule == "\(record.module):\(record.threadHash)")
            #expect(!record.message.hasPrefix("20"), "bare has no timestamp: \(record.message)")
            let timestamp = try #require(record.timestamp)
            #expect(abs(timestamp.timeIntervalSince(start)) < 60, "UTC epoch time: \(timestamp) vs \(start)")
            #expect(record.session == nil, "the logging API itself logs process-level lines")
            let again = try #require(collector.matching("register-again").first)
            #expect(record.threadID != nil && again.threadID == record.threadID, "one logging thread")
        }

        @Test("test_callbackFormats: legacy, JSONL and default")
        func test_callbackFormats() throws {
            let fixture = try LoggingFixture()
            let legacy = LogCollector()
            let jsonl = LogCollector()
            let raw = LogCollector()
            let registrations = [
                try SzLogging.registerCallback(
                    SzLogCallbackOptions(minLevel: .error, format: .legacy), legacy.add),
                try SzLogging.registerCallback(SzLogCallbackOptions(minLevel: .error, format: .jsonl), jsonl.add),
                try SzLogging.registerCallback(SzLogCallbackOptions(minLevel: .error, format: .default), raw.add),
            ]
            fixture.emitError("formats")
            registrations.forEach { $0.unregister() }

            let legacyRecord = try #require(legacy.matching("formats").first)
            #expect(legacyRecord.message.contains("[\(legacyRecord.rawModule)]"), "\(legacyRecord.message)")
            let jsonRecord = try #require(jsonl.matching("formats").first)
            let object = try JSONSerialization.jsonObject(with: Data(jsonRecord.message.utf8)) as? [String: Any]
            #expect(object?["severity"] as? String == "error")
            #expect((object?["message"] as? String)?.contains("formats") == true)
            #expect(raw.matching("formats").count == 1)
        }

        @Test("test_minLevel filters lower-severity messages")
        func test_minLevel() throws {
            let fixture = try LoggingFixture()
            let collector = LogCollector()
            let registration = try SzLogging.registerCallback(minLevel: .critical, collector.add)
            fixture.emitError("filtered")
            registration.unregister()
            #expect(collector.matching("filtered").isEmpty)
        }

        @Test("test_unregister stops delivery, is idempotent and runs on release")
        func test_unregister() throws {
            let fixture = try LoggingFixture()
            let collector = LogCollector()
            let released = ReleaseFlag()
            let registration = try SzLogging.registerCallback(minLevel: .error, released.tracking(collector.add))
            #expect(registration.isRegistered)
            fixture.emitError("unregister-1")
            registration.unregister()
            #expect(!registration.isRegistered)
            #expect(released.isReleased, "native released the closure before unregister() returned")
            registration.unregister()
            fixture.emitError("unregister-2")
            #expect(collector.matching("unregister-1").count == 1)
            #expect(collector.matching("unregister-2").isEmpty)

            let scopedRecords = LogCollector()
            do {
                let scoped = try SzLogging.registerCallback(minLevel: .error, scopedRecords.add)
                fixture.emitError("released-1")
                withExtendedLifetime(scoped) {}
            }
            fixture.emitError("released-2")
            #expect(scopedRecords.matching("released-1").count == 1)
            #expect(scopedRecords.matching("released-2").isEmpty)
        }

        @Test("test_leak keeps a released callback registered")
        func test_leak() throws {
            let fixture = try LoggingFixture()
            let collector = LogCollector()
            do {
                // Stays registered for the rest of the process; ERROR matches
                // the native default level, so it lowers nothing.
                let registration = try SzLogging.registerCallback(minLevel: .error, collector.add)
                registration.leak()
                #expect(registration.isRegistered)
                registration.unregister()
                #expect(registration.isRegistered, "a leaked registration cannot be unregistered")
            }
            fixture.emitError("leaked")
            #expect(collector.matching("leaked").count == 1)
        }

        @Test("test_insideCallback allows every call, and native releases the closure after it returns")
        func test_insideCallback() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            let outcomes = Mutex<[String]>([])
            let handle = Mutex<(any SzLogRegistration)?>(nil)
            let inner = Mutex<(any SzLogRegistration)?>(nil)
            let path = fixture.directory.appendingPathComponent("inside.log").path
            let released = ReleaseFlag()
            let defaultReleased = ReleaseFlag()
            let registration = try SzLogging.registerCallback(
                minLevel: .error,
                released.tracking { record in
                    guard record.message.contains("inside-1") else {
                        return
                    }
                    func attempt(_ name: String, _ body: () throws(SzError) -> Void) {
                        do {
                            try body()
                            outcomes.withLock { $0.append("\(name):ok") }
                        } catch {
                            outcomes.withLock { $0.append("\(name):\(error.kind.rawValue)") }
                        }
                    }
                    attempt("register") { () throws(SzError) in
                        let registered = try SzLogging.registerCallback(minLevel: .error) { _ in }
                        inner.withLock { $0 = registered }
                    }
                    attempt("defaultCallback") { () throws(SzError) in
                        try SzLogging.setDefaultCallback(
                            SzLogCallbackOptions(minLevel: .error), defaultReleased.tracking())
                    }
                    attempt("output") { () throws(SzError) in try SzLogging.setDefaultOutput(.file(path)) }
                    attempt("format") { () throws(SzError) in try SzLogging.setDefaultFormat(.jsonl) }
                    attempt("level") { () throws(SzError) in try SzLogging.setDefaultLogLevel(.error) }
                    handle.withLock { $0?.unregister() }
                    #expect(!released.isReleased, "still running: native releases it after this returns")
                })
            handle.withLock { $0 = registration }
            fixture.emitError("inside-1")
            #expect(!registration.isRegistered)
            #expect(released.isReleased, "released when the last invocation returned")
            #expect(defaultReleased.isReleased, "the default callback replaced by the file output")
            fixture.emitError("inside-2")
            #expect(
                outcomes.withLock { $0 } == ["register:ok", "defaultCallback:ok", "output:ok", "format:ok", "level:ok"])
            #expect(FileManager.default.fileExists(atPath: path))
            #expect(try SzLogging.getDefaultOutput() == .file(path))
            try #require(inner.withLock { $0 }).unregister()
        }

        @Test("test_setDefaultCallback replaces the default sink until the output changes")
        func test_setDefaultCallback() throws {
            let fixture = try LoggingFixture()
            let bare = LogCollector()
            let bareReleased = ReleaseFlag()
            try SzLogging.setDefaultCallback(SzLogCallbackOptions(minLevel: .error), bareReleased.tracking(bare.add))
            #expect(try SzLogging.getDefaultOutput() == .callback)
            #expect(try SzLogging.getDefaultFormat() == .bare)
            fixture.emitError("default-bare")
            let legacy = LogCollector()
            let legacyReleased = ReleaseFlag()
            try SzLogging.setDefaultCallback(
                SzLogCallbackOptions(minLevel: .warn, format: .legacy), legacyReleased.tracking(legacy.add))
            #expect(bareReleased.isReleased, "native releases a replaced default callback")
            #expect(try SzLogging.getDefaultFormat() == .legacy)
            #expect(try SzLogging.getDefaultLogLevel() == .warn)
            fixture.emitError("default-legacy")
            try SzLogging.setDefaultOutput(.null)
            #expect(legacyReleased.isReleased, "and when the output replaces it")
            fixture.emitError("default-replaced")

            // A refused default callback is released by the SDK, not native.
            let refused = ReleaseFlag()
            expectSzError(.badInput) { try SzLogging.setDefault(99, SzLogFormat.bare.rawValue, refused.tracking()) }
            #expect(refused.isReleased)
            #expect(try SzLogging.getDefaultOutput() == .null, "the previous output is kept")

            let bareRecord = try #require(bare.matching("default-bare").first)
            #expect(!bareRecord.message.hasPrefix("20"), "\(bareRecord.message)")
            let legacyRecord = try #require(legacy.matching("default-legacy").first)
            #expect(legacyRecord.message.contains("[\(legacyRecord.rawModule)]"), "\(legacyRecord.message)")
            #expect(bare.matching("default-legacy").isEmpty)
            #expect(legacy.matching("default-replaced").isEmpty)
        }

        @Test("test_defaultOutputFile writes JSONL, kept across output changes")
        func test_defaultOutputFile() throws {
            let fixture = try LoggingFixture()
            let path = fixture.directory.appendingPathComponent("missing/nested/sz.log").path
            try SzLogging.setDefaultOutput(.file(path))
            #expect(FileManager.default.fileExists(atPath: path), "parent directories are created")
            #expect(try SzLogging.getDefaultOutput() == .file(path))
            try SzLogging.setDefaultFormat(.jsonl)
            #expect(try SzLogging.getDefaultFormat() == .jsonl)
            fixture.emitError("file-jsonl")
            try SzLogging.setDefaultOutput(.null)  // flushes and closes

            let line = try #require(fixture.readFile(path).split(separator: "\n").first { $0.contains("file-jsonl") })
            let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
            #expect(object?["severity"] as? String == "error", "\(line)")

            // Changing the output keeps the format, and a file is truncated.
            try SzLogging.setDefaultOutput(.file(path))
            fixture.emitError("file-kept")
            try SzLogging.setDefaultOutput(.stdout)
            #expect(try SzLogging.getDefaultOutput() == .stdout)
            try SzLogging.setDefaultOutput(.stderr)
            #expect(try SzLogging.getDefaultOutput() == .stderr)
            try SzLogging.setDefaultOutput(.null)
            #expect(try SzLogging.getDefaultOutput() == .null)
            let text = try fixture.readFile(path)
            #expect(!text.contains("file-jsonl"), "\(text)")
            let kept = try #require(text.split(separator: "\n").first { $0.contains("file-kept") })
            #expect(kept.hasPrefix("{"), "\(kept)")

            // Append mode keeps what is there.
            try SzLogging.setDefaultOutput(.appendFile(path))
            #expect(try SzLogging.getDefaultOutput() == .appendFile(path))
            fixture.emitError("file-appended")
            try SzLogging.setDefaultOutput(.null)
            let appended = try fixture.readFile(path)
            #expect(appended.contains("file-kept") && appended.contains("file-appended"), "\(appended)")
        }

        @Test("test_defaultOutputFileErrors: unusable outputs are refused and the previous one kept")
        func test_defaultOutputFileErrors() throws {
            let fixture = try LoggingFixture()
            expectSzError(.badInput) { try SzLogging.setDefaultOutput(.file("")) }
            expectSzError(.badInput) { try SzLogging.setDefaultOutput(.appendFile("")) }
            expectSzError(.badInput) { try SzLogging.setDefaultOutput(.file("a\0b.log")) }
            let error = expectSzError(.badInput) {
                try SzLogging.setDefaultOutput(.file(fixture.unopenablePath("bad")))
            }
            #expect(error?.message.contains("bad.log") == true)
            #expect(error?.message.contains("could not be opened") == true)
            expectSzError(.badInput) { try SzLogging.setDefaultOutput(.file(fixture.directory.path)) }
            let callback = expectSzError(.badInput) { try SzLogging.setDefaultOutput(.callback) }
            #expect(callback?.message.contains("setDefaultCallback") == true)
            #expect(try SzLogging.getDefaultOutput() == .null, "the previous output is kept")
        }

        @Test("test_status: native logging returns map to errors")
        func test_status() throws {
            try SzLogging.check(0, "f")
            let invalid = expectSzError(.badInput) { try SzLogging.check(-1, "f") }
            #expect(invalid?.message == "f: invalid argument")
            let unopened = expectSzError(.badInput) { try SzLogging.check(-2, "f") }
            #expect(unopened?.message.contains("could not be opened") == true)
            let exiting = expectSzError(.unrecoverable) { try SzLogging.check(-3, "f") }
            #expect(exiting?.message.contains("process exit") == true)
            let other = expectSzError(.general) { try SzLogging.check(-9, "f") }
            #expect(other?.message == "f: unexpected status -9")

            #expect(try SzLogging.levelFromNative(3, "f") == .warn)
            expectSzError(.unrecoverable) { _ = try SzLogging.levelFromNative(-3, "f") }
            let level = expectSzError(.general) { _ = try SzLogging.levelFromNative(7, "f") }
            #expect(level?.message == "f: unexpected level 7")

            #expect(try SzLogging.formatFromNative(1) == .jsonl)
            expectSzError(.unrecoverable) { _ = try SzLogging.formatFromNative(-3) }
            let format = expectSzError(.general) { _ = try SzLogging.formatFromNative(4) }
            #expect(format?.message == "SzLogging_getDefaultFormatter: unexpected format 4")

            let outputs: [(Int32, SzLogOutput)] = [
                (0, .stderr), (1, .stdout), (2, .file("p")), (3, .null), (4, .callback), (5, .appendFile("p")),
            ]
            for (value, output) in outputs {
                #expect(try SzLogging.outputFromNative(value, path: "p") == output)
            }
            expectSzError(.unrecoverable) { _ = try SzLogging.outputFromNative(-3, path: "") }
            let output = expectSzError(.general) { _ = try SzLogging.outputFromNative(6, path: "") }
            #expect(output?.message == "SzLogging_getDefaultOutput: unexpected output 6")
        }

        @Test("test_defaultGetters read back the default sink's level and format")
        func test_defaultGetters() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            for level in SzLogLevel.allCases {
                try SzLogging.setDefaultLogLevel(level)
                #expect(try SzLogging.getDefaultLogLevel() == level)
            }
            for format in SzLogFormat.allCases {
                try SzLogging.setDefaultFormat(format)
                #expect(try SzLogging.getDefaultFormat() == format)
            }
            try SzLogging.setDefaultLogLevel(.error)
        }

        @Test("test_callbackLevel changes one registration's level in place")
        func test_callbackLevel() throws {
            let fixture = try LoggingFixture()
            let collector = LogCollector()
            let registration = try SzLogging.registerCallback(minLevel: .critical, collector.add)
            #expect(try registration.getLevel() == .critical)
            fixture.emitError("level-critical")
            try registration.setLevel(.debug)
            #expect(try registration.getLevel() == .debug)
            #expect(try SzLogging.getEffectiveLogLevel() == .debug, "native recomputes the effective level")
            fixture.emitError("level-debug")
            registration.unregister()
            #expect(collector.matching("level-critical").isEmpty)
            #expect(collector.matching("level-debug").count == 1)

            // Native refuses an unregistered handle (handles are never reused).
            expectSzError(.badInput) { try registration.setLevel(.info) }
            expectSzError(.badInput) { _ = try registration.getLevel() }
        }

        @Test("test_threadLocal delivers only the registering thread's messages")
        func test_threadLocal() throws {
            let fixture = try LoggingFixture()
            let collector = LogCollector()
            let registration = try SzLogging.registerThreadLocalCallback(
                SzLogCallbackOptions(minLevel: .error), collector.add)
            fixture.emitError("local-mine")
            fixture.emitErrorOnAnotherThread("local-other")
            registration.unregister()
            #expect(collector.matching("local-mine").count == 1)
            #expect(collector.matching("local-other").isEmpty)

            let capture = try SzLogging.captureThreadLogs(SzLogCallbackOptions(minLevel: .error))
            fixture.emitError("capture-mine")
            fixture.emitErrorOnAnotherThread("capture-other")
            let captured = capture.finish()
            fixture.emitError("capture-after")
            #expect(captured.filter { $0.message.contains("capture-mine") }.count == 1, "\(captured)")
            #expect(!captured.contains { $0.message.contains("capture-other") || $0.message.contains("capture-after") })
            #expect(capture.finish().isEmpty)
        }

        @Test("test_captureFinish: concurrent calls give every record to one caller")
        func test_captureFinishRace() throws {
            let fixture = try LoggingFixture()
            // A capture whose callback, on thread X, records "before", blocks,
            // then records "after": a finish that does not wait for X would
            // split the two.
            let buffer = LogRecordBuffer()
            let entered = DispatchSemaphore(value: 0)
            let proceed = DispatchSemaphore(value: 0)
            let registration = try SzLogging.registerCallback(SzLogCallbackOptions(minLevel: .error)) { record in
                guard record.message.contains("finish-race") else { return }
                buffer.add(SzLogRecord(level: record.level, rawModule: record.rawModule, message: "before"))
                entered.signal()
                _ = proceed.wait(timeout: .now() + .seconds(10))
                buffer.add(SzLogRecord(level: record.level, rawModule: record.rawModule, message: "after"))
            }
            let capture = SzLogCapture(registration: registration, buffer: buffer)
            let results = Mutex<[[String]]>([])
            let finished = DispatchSemaphore(value: 0)
            let finisher = {
                Thread {
                    let messages = capture.finish().map(\.message)
                    results.withLock { $0.append(messages) }
                    finished.signal()
                }
            }
            let path = fixture.unopenablePath("finish-race")
            let x = Thread { _ = SzLogging_setDefaultOutput(SzLogOutputType.file.rawValue, path) }
            x.start()
            #expect(entered.wait(timeout: .now() + .seconds(10)) == .success, "the capture is in flight on X")
            finisher().start()
            // The first finish is inside its unregister, waiting for X.
            while registration.isRegistered { usleep(1000) }
            finisher().start()
            // Give the second finish time to return early (as it would without
            // the lock) before X is released.
            usleep(300_000)
            proceed.signal()
            #expect(finished.wait(timeout: .now() + .seconds(10)) == .success)
            #expect(finished.wait(timeout: .now() + .seconds(10)) == .success)
            let split = results.withLock { $0 }
            #expect(split.count == 2)
            #expect(split.contains(["before", "after"]), "\(split)")
            #expect(split.contains([]), "\(split)")
        }

        @Test("test_effectiveLogLevel follows the default level and registered callbacks")
        func test_effectiveLogLevel() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            try SzLogging.setDefaultLogLevel(.warn)
            #expect(try SzLogging.getEffectiveLogLevel() == .warn)
            try SzLogging.setDefaultLogLevel(.off)
            // At most ERROR: test_leak's callback stays registered at ERROR.
            #expect(try SzLogging.getEffectiveLogLevel() >= .error)

            let registration = try SzLogging.registerCallback(minLevel: .debug) { _ in }
            #expect(try SzLogging.getEffectiveLogLevel() == .debug, "lowered to the callback's level")
            try SzLogging.setDefaultLogLevel(.error)
            #expect(try SzLogging.getEffectiveLogLevel() == .debug, "kept for the callback")
            registration.unregister()
            try SzLogging.setDefaultLogLevel(.error)
            #expect(try SzLogging.getEffectiveLogLevel() == .error)
        }

        @Test("test_traceLogging: a callback at trace level receives the runtime's init trace")
        func test_traceLogging() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            let repository = try TestRepository()
            defer { repository.remove() }
            let collector = LogCollector()
            let registration = try SzLogging.registerCallback(minLevel: .trace, collector.add)
            let environment = try SzCoreEnvironment(
                instanceName: "logging-verbose", settings: repository.settings)
            _ = try environment.getEngine()
            environment.destroy()
            registration.unregister()

            let trace = collector.records.filter {
                $0.level == .trace && $0.message.hasPrefix("SzEnvironment_init(")
            }
            #expect(trace.count == 1, "\(collector.records)")
            #expect(trace.first?.message.contains("logging-verbose") == true)
            #expect(trace.first?.session == nil, "runtime initialization is process-level")
            #expect(collector.records.contains { $0.session == "logging-verbose" }, "lines logged for the session")
        }

        @Test("test_nativeBoundary drops invalid deliveries, reads only the record's size, releases refusals")
        func test_nativeBoundary() throws {
            let collector = LogCollector()
            let slot = LogCallbackSlot(collector.add)
            let userData = Unmanaged.passUnretained(slot).toOpaque()
            let shortSize = try #require(LogRecordFields.sessionEnd) - 1
            "m:h".withCString { module in
                "boundary".withCString { message in
                    "s".withCString { session in
                        func deliver(
                            _ level: Int32, _ module: UnsafePointer<CChar>?, _ message: UnsafePointer<CChar>?,
                            size: Int = MemoryLayout<NativeLogRecord>.size, _ data: UnsafeMutableRawPointer? = nil
                        ) {
                            var record = NativeLogRecord(
                                size: size, level: level, module: module, message: message, timestamp_ns: 42,
                                thread_id: 7, session: session)
                            logTrampoline(&record, data ?? userData)
                        }
                        logTrampoline(nil, userData)
                        withUnsafePointer(to: NativeLogRecord()) { logTrampoline($0, nil) }
                        deliver(SzLogLevel.info.rawValue, nil, message)
                        deliver(SzLogLevel.info.rawValue, module, nil)
                        deliver(SzLogLevel.off.rawValue, module, message)
                        deliver(99, module, message)
                        deliver(-1, module, message)
                        deliver(SzLogLevel.info.rawValue, module, message)
                        // A record from a libSz that predates `session`.
                        deliver(
                            SzLogLevel.warn.rawValue, module, message,
                            size: shortSize)
                        slot.active.store(false, ordering: .releasing)
                        deliver(SzLogLevel.info.rawValue, module, message)
                    }
                }
            }
            #expect(
                collector.records == [
                    SzLogRecord(
                        level: .info, rawModule: "m:h", message: "boundary", timestampNs: 42, threadID: 7, session: "s"),
                    SzLogRecord(level: .warn, rawModule: "m:h", message: "boundary", timestampNs: 42, threadID: 7),
                ])

            // `session` is the last field of this SDK's header.
            #expect(LogRecordFields.sessionEnd == MemoryLayout<NativeLogRecord>.size)

            // The release hook drops native's reference; null is ignored.
            let released = ReleaseFlag()
            logRelease(Unmanaged.passRetained(LogCallbackSlot(released.tracking())).toOpaque())
            #expect(released.isReleased)
            logRelease(nil)

            // A refused registration is released by the SDK, not native.
            let refused = ReleaseFlag()
            let error = expectSzError(.unrecoverable) {
                _ = try SzLogging.register(
                    SzLogLevel.error.rawValue, SzLogFormat.bare.rawValue, 99, refused.tracking())
            }
            #expect(error?.message.contains("refused") == true)
            #expect(refused.isReleased)
        }
    }
}
