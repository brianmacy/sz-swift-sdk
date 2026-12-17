import CSenzing
import Foundation
import SenzingTestSupport
import Synchronization
import Testing

@testable import SenzingSDK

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
/// the native defaults (stderr, legacy format, ERROR) are restored on exit.
/// Tests change logging only while no engine is initialized, as the
/// ``SzLogging`` usage rule asks.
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
        SzLogging.setDefaultLogLevel(.error)
    }

    deinit {
        try? SzLogging.setDefaultOutput(.stderr)
        try? SzLogging.setDefaultFormat(.legacy)
        SzLogging.setDefaultLogLevel(.error)
        try? FileManager.default.removeItem(at: directory)
    }

    /// A path that cannot be opened, naming `marker`.
    func unopenablePath(_ marker: String) -> String {
        blocker.appendingPathComponent("\(marker).log").path
    }

    /// Makes native log an ERROR that names `marker`, on the calling thread.
    ///
    /// Native `SzLogging_setDefaultOutput` with a file it cannot open logs the
    /// failure and keeps the previous output. The SDK rejects such a path
    /// before the native call, so this calls native directly.
    func emitError(_ marker: String) {
        SzLogging_setDefaultOutput(SzLogOutputType.file.rawValue, unopenablePath(marker))
    }

    func readFile(_ path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }
}

/// Reports its release to a weak reference.
final class ReleaseCanary: Sendable {}

/// Reports, when released, whether the releasing thread was inside a log
/// callback.
final class DepthWitness: Sendable {
    private let onRelease: @Sendable (Bool) -> Void

    init(_ onRelease: @escaping @Sendable (Bool) -> Void) {
        self.onRelease = onRelease
    }

    deinit {
        onRelease(LogCallbackDepth.isInside)
    }
}

/// Drives a ``LogCallbackShell`` directly, with no native call: counts the
/// calls its callback runs and the violations of the release protocol.
final class ShellProbe: Sendable {
    let running = Atomic(0)
    let calls = Atomic(0)
    let releases = Atomic(0)
    let violations = Atomic(0)
    let deactivated = Atomic(false)
    private let shell = Mutex<LogCallbackShell?>(nil)

    /// Counts the callback's release, which must happen while no call runs.
    private final class Witness: Sendable {
        let probe: ShellProbe

        init(_ probe: ShellProbe) {
            self.probe = probe
        }

        deinit {
            probe.releases.wrappingAdd(1, ordering: .sequentiallyConsistent)
            if probe.running.load(ordering: .sequentiallyConsistent) != 0 {
                probe.violations.wrappingAdd(1, ordering: .sequentiallyConsistent)
            }
        }
    }

    /// A shell whose callback flags any call that starts after deactivation
    /// or runs after the release; with `releaseFromInside`, the callback
    /// deactivates and releases its own shell, as an unregistration inside a
    /// callback does.
    func install(releaseFromInside: Bool = true) -> LogCallbackShell {
        let witness = Witness(self)
        let shell = LogCallbackShell.permanent { [witness] record in
            let probe = witness.probe
            probe.running.wrappingAdd(1, ordering: .sequentiallyConsistent)
            probe.calls.wrappingAdd(1, ordering: .sequentiallyConsistent)
            let current = probe.shell.withLock { $0 }
            if record.message == "after" || current?.isReleased != false {
                probe.violations.wrappingAdd(1, ordering: .sequentiallyConsistent)
            }
            // Stay running a little, then check again: a release while this
            // call runs shows here (the call's own copy keeps the witness).
            for _ in 0..<32 {
                _ = probe.deactivated.load(ordering: .sequentiallyConsistent)
            }
            if current?.isReleased != false {
                probe.violations.wrappingAdd(1, ordering: .sequentiallyConsistent)
            }
            if releaseFromInside, let current {
                current.deactivate()
                current.releaseIfIdle()
                if current.isReleased {
                    probe.violations.wrappingAdd(1, ordering: .sequentiallyConsistent)
                }
            }
            probe.running.wrappingSubtract(1, ordering: .sequentiallyConsistent)
        }
        self.shell.withLock { $0 = shell }
        return shell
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
            #expect(SzLogOutputType.allCases.map(\.rawValue) == Array(0...3))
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

            let record = SzLogRecord(level: .info, rawModule: "a:b:82eb15f5", message: "hello")
            #expect(record.module == "a:b" && record.threadHash == "82eb15f5")
            #expect(record.rawModule == "a:b:82eb15f5" && record.message == "hello" && record.level == .info)
            let bare = SzLogRecord(level: .info, rawModule: "solo", message: "")
            #expect(bare.module == "solo" && bare.threadHash.isEmpty)
        }

        @Test("test_independentOfEnvironment: no environment needed; the environment uses what is configured")
        func test_independentOfEnvironment() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            let repository = try TestRepository()
            defer { repository.remove() }

            // Before any environment exists: register and change sinks.
            #expect(SzCoreEnvironment.getActiveInstance() == nil, "no environment is active")
            let collector = LogCollector()
            let registration = try SzLogging.registerCallback(minLevel: .trace, collector.add)
            fixture.emitError("independent-before")

            // The environment logs to the callback configured before it. Only
            // the level changes during its life (registrations and sinks change
            // only before initialization or after destroy on Senzing 4.5).
            let environment = try SzCoreEnvironment(
                instanceName: "logging-independent", settings: repository.settings, verboseLogging: true)
            _ = try environment.getEngine()
            SzLogging.setDefaultLogLevel(.warn)
            #expect(SzLogging.getEffectiveLogLevel() == .trace, "kept for the callback")

            // After destroy(): the registration outlives the environment.
            environment.destroy()
            #expect(registration.isRegistered)
            fixture.emitError("independent-after")
            registration.unregister()
            SzLogging.setDefaultLogLevel(.error)

            #expect(collector.matching("independent-before").count == 1)
            let trace = collector.records.filter { $0.level == .trace && $0.message.contains("Sz_init(") }
            #expect(trace.first?.message.contains("logging-independent") == true, "\(collector.records.count) records")
            #expect(collector.matching("independent-after").count == 1)
        }

        @Test("test_registerCallback receives native messages in the bare format")
        func test_registerCallback() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            let collector = LogCollector()
            let registration = try SzLogging.registerCallback(minLevel: .error, collector.add)
            fixture.emitError("register-bare")
            registration.unregister()

            let records = collector.matching("register-bare")
            try #require(records.count == 1)
            let record = records[0]
            #expect(record.level == .error)
            #expect(!record.module.isEmpty && !record.threadHash.isEmpty)
            #expect(record.rawModule == "\(record.module):\(record.threadHash)")
            #expect(!record.message.hasPrefix("20"), "bare has no timestamp: \(record.message)")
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
            let registration = try SzLogging.registerCallback(minLevel: .error, collector.add)
            #expect(registration.isRegistered)
            fixture.emitError("unregister-1")
            registration.unregister()
            #expect(!registration.isRegistered)
            registration.unregister()
            fixture.emitError("unregister-2")
            #expect(collector.matching("unregister-1").count == 1)
            #expect(collector.matching("unregister-2").isEmpty)

            let released = LogCollector()
            do {
                let scoped = try SzLogging.registerCallback(minLevel: .error, released.add)
                fixture.emitError("released-1")
                withExtendedLifetime(scoped) {}
            }
            fixture.emitError("released-2")
            #expect(released.matching("released-1").count == 1)
            #expect(released.matching("released-2").isEmpty)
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

        @Test("test_insideCallback refuses sink changes and defers unregistration")
        func test_insideCallback() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            let outcomes = Mutex<[String]>([])
            let handle = Mutex<(any SzLogRegistration)?>(nil)
            let directory = fixture.directory.path
            let registration = try SzLogging.registerCallback(minLevel: .error) { record in
                guard record.message.contains("inside") else {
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
                    _ = try SzLogging.registerCallback(minLevel: .error) { _ in }
                }
                attempt("defaultCallback") { () throws(SzError) in
                    try SzLogging.setDefaultCallback(SzLogCallbackOptions(minLevel: .error)) { _ in }
                }
                attempt("output") { () throws(SzError) in try SzLogging.setDefaultOutput(.file(directory + "/x.log")) }
                attempt("format") { () throws(SzError) in try SzLogging.setDefaultFormat(.jsonl) }
                attempt("level") { () throws(SzError) in SzLogging.setDefaultLogLevel(.error) }
                handle.withLock { $0?.unregister() }
            }
            handle.withLock { $0 = registration }
            fixture.emitError("inside-1")
            #expect(!registration.isRegistered)
            fixture.emitError("inside-2")
            let failure = SzErrorKind.configuration.rawValue
            #expect(
                outcomes.withLock { $0 } == [
                    "register:\(failure)", "defaultCallback:\(failure)", "output:\(failure)", "format:\(failure)",
                    "level:ok",
                ]
            )
            #expect(!FileManager.default.fileExists(atPath: directory + "/x.log"))
        }

        @Test("test_setDefaultCallback replaces the default sink until the output changes")
        func test_setDefaultCallback() throws {
            let fixture = try LoggingFixture()
            let bare = LogCollector()
            try SzLogging.setDefaultCallback(SzLogCallbackOptions(minLevel: .error), bare.add)
            fixture.emitError("default-bare")
            let legacy = LogCollector()
            try SzLogging.setDefaultCallback(SzLogCallbackOptions(minLevel: .error, format: .legacy), legacy.add)
            fixture.emitError("default-legacy")
            try SzLogging.setDefaultOutput(.null)
            fixture.emitError("default-replaced")

            let bareRecord = try #require(bare.matching("default-bare").first)
            #expect(!bareRecord.message.hasPrefix("20"), "\(bareRecord.message)")
            let legacyRecord = try #require(legacy.matching("default-legacy").first)
            #expect(legacyRecord.message.contains("[\(legacyRecord.rawModule)]"), "\(legacyRecord.message)")
            #expect(bare.matching("default-legacy").isEmpty)
            #expect(legacy.matching("default-replaced").isEmpty)
        }

        @Test("test_defaultOutputFile writes JSONL after the output change resets the format")
        func test_defaultOutputFile() throws {
            let fixture = try LoggingFixture()
            let path = fixture.directory.appendingPathComponent("missing/nested/sz.log").path
            try SzLogging.setDefaultOutput(.file(path))
            #expect(FileManager.default.fileExists(atPath: path), "parent directories are created")
            try SzLogging.setDefaultFormat(.jsonl)
            fixture.emitError("file-jsonl")
            try SzLogging.setDefaultOutput(.null)  // flushes and closes

            let line = try #require(fixture.readFile(path).split(separator: "\n").first { $0.contains("file-jsonl") })
            let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
            #expect(object?["severity"] as? String == "error", "\(line)")

            // Changing the output resets the format to legacy, and truncates.
            try SzLogging.setDefaultOutput(.file(path))
            fixture.emitError("file-legacy")
            try SzLogging.setDefaultOutput(.stdout)
            try SzLogging.setDefaultOutput(.stderr)
            try SzLogging.setDefaultOutput(.null)
            let text = try fixture.readFile(path)
            #expect(!text.contains("file-jsonl"), "\(text)")
            let legacy = try #require(text.split(separator: "\n").first { $0.contains("file-legacy") })
            #expect(!legacy.hasPrefix("{"), "\(legacy)")
        }

        @Test("test_defaultOutputFile rejects unusable paths before native")
        func test_defaultOutputFileErrors() throws {
            let fixture = try LoggingFixture()
            expectSzError(.badInput) { try SzLogging.setDefaultOutput(.file("")) }
            expectSzError(.badInput) { try SzLogging.setDefaultOutput(.file("a\0b.log")) }
            let error = expectSzError(.badInput) {
                try SzLogging.setDefaultOutput(.file(fixture.unopenablePath("bad")))
            }
            #expect(error?.message.contains("bad.log") == true)
            expectSzError(.badInput) { try SzLogging.setDefaultOutput(.file(fixture.directory.path)) }
        }

        @Test("test_effectiveLogLevel follows the default level and registered callbacks")
        func test_effectiveLogLevel() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            SzLogging.setDefaultLogLevel(.warn)
            #expect(SzLogging.getEffectiveLogLevel() == .warn)
            SzLogging.setDefaultLogLevel(.off)
            // At most ERROR: test_leak's callback stays registered at ERROR.
            #expect(SzLogging.getEffectiveLogLevel() >= .error)

            let registration = try SzLogging.registerCallback(minLevel: .debug) { _ in }
            #expect(SzLogging.getEffectiveLogLevel() == .debug, "lowered to the callback's level")
            SzLogging.setDefaultLogLevel(.error)
            #expect(SzLogging.getEffectiveLogLevel() == .debug, "kept for the callback")
            registration.unregister()
            SzLogging.setDefaultLogLevel(.error)
            #expect(SzLogging.getEffectiveLogLevel() == .error)
        }

        @Test("test_verboseLogging delivers engine trace messages to a callback")
        func test_verboseLogging() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            let collector = LogCollector()
            let registration = try SzLogging.registerCallback(minLevel: .trace, collector.add)
            let environment = try SzCoreEnvironment(instanceName: "logging-verbose", verboseLogging: true)
            // No repository in the settings: initialization fails, after logging.
            expectSzError(.general) { _ = try environment.getEngine() }
            environment.destroy()
            registration.unregister()

            let trace = collector.records.filter { $0.level == .trace && $0.message.contains("Sz_init(") }
            #expect(trace.count == 1, "\(collector.records)")
            #expect(trace.first?.message.contains("logging-verbose") == true)
        }

        @Test("test_nativeBoundary drops invalid deliveries and refused registrations")
        func test_nativeBoundary() throws {
            let collector = LogCollector()
            let shell = LogCallbackShell.permanent(collector.add)
            let userData = shell.userData
            "m:h".withCString { module in
                "boundary".withCString { message in
                    logTrampoline(SzLogLevel.info.rawValue, nil, message, userData)
                    logTrampoline(SzLogLevel.info.rawValue, module, nil, userData)
                    logTrampoline(SzLogLevel.info.rawValue, module, message, nil)
                    logTrampoline(SzLogLevel.off.rawValue, module, message, userData)
                    logTrampoline(99, module, message, userData)
                    logTrampoline(-1, module, message, userData)
                    logTrampoline(SzLogLevel.info.rawValue, module, message, userData)
                    shell.deactivate()
                    logTrampoline(SzLogLevel.info.rawValue, module, message, userData)
                    shell.releaseIfIdle()
                    // The shell is permanent: native may still call it.
                    logTrampoline(SzLogLevel.info.rawValue, module, message, userData)
                }
            }
            #expect(collector.records == [SzLogRecord(level: .info, rawModule: "m:h", message: "boundary")])
            #expect(shell.isReleased && !shell.isActive)

            // A refused registration releases its callback at once.
            let canary = ReleaseCanary()
            let refused = LogCallbackShell.permanent { [canary] _ in _ = canary }
            let error = expectSzError(.unrecoverable) { _ = try SzCoreLogRegistration.adopt(nil, shell: refused) }
            #expect(error?.message.contains("refused") == true)
            #expect(refused.isReleased && !refused.isActive)
        }

        @Test("test_releaseCaptures: unregistering or replacing a callback releases what it captures")
        func test_releaseCaptures() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            weak var unregistered: ReleaseCanary?
            weak var scoped: ReleaseCanary?
            weak var firstDefault: ReleaseCanary?
            weak var secondDefault: ReleaseCanary?
            let registration: any SzLogRegistration
            do {
                let canary = ReleaseCanary()
                unregistered = canary
                registration = try SzLogging.registerCallback(minLevel: .error) { [canary] _ in _ = canary }
            }
            #expect(unregistered != nil, "kept while registered")
            registration.unregister()
            #expect(unregistered == nil)

            do {
                let canary = ReleaseCanary()
                scoped = canary
                let released = try SzLogging.registerCallback(minLevel: .error) { [canary] _ in _ = canary }
                withExtendedLifetime(released) {}
            }
            #expect(scoped == nil, "released registration")

            do {
                let first = ReleaseCanary()
                let second = ReleaseCanary()
                firstDefault = first
                secondDefault = second
                try SzLogging.setDefaultCallback(SzLogCallbackOptions(minLevel: .error)) { [first] _ in _ = first }
                try SzLogging.setDefaultCallback(SzLogCallbackOptions(minLevel: .error)) { [second] _ in _ = second }
            }
            #expect(firstDefault == nil, "replaced by another default callback")
            #expect(secondDefault != nil, "the current default callback is kept")
            try SzLogging.setDefaultOutput(.null)
            #expect(secondDefault == nil, "replaced by an output")
        }

        @Test("test_shellInsideCallback: released inside its own call, the callback goes when that call returns")
        func test_shellInsideCallback() {
            let probe = ShellProbe()
            let shell = probe.install()
            shell.invoke {
                SzLogRecord(level: .info, rawModule: "m:h", message: "self")
            }
            #expect(probe.calls.load(ordering: .sequentiallyConsistent) == 1)
            #expect(probe.releases.load(ordering: .sequentiallyConsistent) == 1, "released once its call returned")
            #expect(probe.violations.load(ordering: .sequentiallyConsistent) == 0)
            shell.invoke { SzLogRecord(level: .info, rawModule: "m:h", message: "late") }
            #expect(probe.calls.load(ordering: .sequentiallyConsistent) == 1, "never invoked after release")
        }

        @Test("test_releaseOnLoggingThread: captures released as a call returns see themselves inside a callback")
        func test_releaseOnLoggingThread() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            let seen = Mutex<[Bool]>([])
            let handle = Mutex<(any SzLogRegistration)?>(nil)
            do {
                // The callback unregisters itself, so its last running call
                // releases it, on native's logging thread inside native's sink
                // iteration: a capture's deinit must not reach native there.
                let witness = DepthWitness { inside in seen.withLock { $0.append(inside) } }
                let registration = try SzLogging.registerCallback(minLevel: .error) { [witness] record in
                    guard record.message.contains("depth-release") else {
                        return
                    }
                    withExtendedLifetime(witness) {}
                    handle.withLock { $0?.unregister() }
                }
                handle.withLock { $0 = registration }
            }
            fixture.emitError("depth-release")
            #expect(seen.withLock { $0 } == [true])
        }

        @Test("test_shellLastLeaver: only the last invocation to leave a released shell releases it")
        func test_shellLastLeaver() {
            // K runs; inside it, I enters, the release happens inside I, I
            // leaves, and J enters and leaves after the release. None of them
            // may release the callback while K still runs; K's leaving does.
            let box = Mutex<LogCallbackShell?>(nil)
            let steps = Mutex<[String]>([])
            @Sendable func record(_ message: String) -> SzLogRecord {
                SzLogRecord(level: .info, rawModule: "m:h", message: message)
            }
            let shell = LogCallbackShell.permanent { incoming in
                guard let shell = box.withLock({ $0 }) else {
                    return
                }
                switch incoming.message {
                case "K":
                    shell.invoke { record("I") }
                    steps.withLock { $0.append("after I: released \(shell.isReleased)") }
                    shell.invoke { record("J") }
                    steps.withLock { $0.append("after J: released \(shell.isReleased)") }
                case "I":
                    shell.deactivate()
                    shell.releaseIfIdle()
                    steps.withLock { $0.append("I released it: released \(shell.isReleased)") }
                default:
                    steps.withLock { $0.append("ran \(incoming.message) after the release") }
                }
            }
            box.withLock { $0 = shell }
            shell.invoke { record("K") }
            #expect(
                steps.withLock { $0 } == [
                    "I released it: released false", "after I: released false", "after J: released false",
                ])
            #expect(shell.isReleased && !shell.isActive, "released when K left")
        }

        @Test("test_shellConcurrent: threads invoke while one releases; one release, never while running")
        func test_shellConcurrent() {
            // Few workers, so the in-flight count often reaches zero, and many
            // short rounds, so a release often lands while one invocation is
            // leaving and another entering. Dedicated threads, so the releaser
            // and the workers make progress even on one CPU.
            let workers = 2
            for round in 0..<2_000 {
                let probe = ShellProbe()
                let shell = probe.install(releaseFromInside: false)
                let finished = DispatchGroup()
                func start(_ body: @escaping @Sendable () -> Void) {
                    finished.enter()
                    Thread {
                        body()
                        finished.leave()
                    }.start()
                }
                start {
                    while probe.calls.load(ordering: .sequentiallyConsistent) < round % 64 {}
                    shell.deactivate()
                    probe.deactivated.store(true, ordering: .sequentiallyConsistent)
                    shell.releaseIfIdle()
                }
                for _ in 0..<workers {
                    start {
                        var extra = 0
                        while extra < 64 {
                            // Invocations that begin after deactivate() returned must not run.
                            let after = probe.deactivated.load(ordering: .sequentiallyConsistent)
                            shell.invoke {
                                SzLogRecord(level: .info, rawModule: "m:h", message: after ? "after" : "before")
                            }
                            extra += after ? 1 : 0
                        }
                    }
                }
                finished.wait()
                let calls = probe.calls.load(ordering: .sequentiallyConsistent)
                shell.invoke { SzLogRecord(level: .info, rawModule: "m:h", message: "late") }
                let outcome = (
                    violations: probe.violations.load(ordering: .sequentiallyConsistent),
                    releases: probe.releases.load(ordering: .sequentiallyConsistent),
                    released: shell.isReleased && !shell.isActive,
                    lateCalls: probe.calls.load(ordering: .sequentiallyConsistent) - calls
                )
                guard outcome == (0, 1, true, 0) else {
                    Issue.record("round \(round): \(outcome)")
                    return
                }
            }
        }

        @Test("test_loggingLockReentrant: a callback native runs under the logging lock may set the level")
        func test_loggingLockReentrant() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }

            // Native logs on the calling thread while this thread holds the
            // lock, as on a native failure path inside a locked SDK call; the
            // callback's setDefaultLogLevel re-enters instead of deadlocking.
            let levels = Mutex<[SenzingSDK.SzLogLevel]>([])
            let registration = try SzLogging.registerCallback(minLevel: .error) { record in
                guard record.message.contains("locked-reentry") else {
                    return
                }
                SzLogging.setDefaultLogLevel(.error)
                levels.withLock { $0.append(SzLogging.getEffectiveLogLevel()) }
            }
            let unopenable = fixture.unopenablePath("locked-reentry")
            let done = DispatchSemaphore(value: 0)
            let nested = Atomic(0)
            Thread {
                nested.store(LoggingLock.run { LoggingLock.run { 42 } }, ordering: .sequentiallyConsistent)
                LoggingLock.run { SzLogging_setDefaultOutput(SzLogOutputType.file.rawValue, unopenable) }
                done.signal()
            }.start()
            if done.wait(timeout: .now() + 60) == .timedOut {
                fatalError("deadlock: a thread waited on the logging lock it holds")
            }
            registration.unregister()
            #expect(nested.load(ordering: .sequentiallyConsistent) == 42)
            #expect(levels.withLock { $0 } == [.error])
        }

        #if os(macOS)
        @Test("test_defaultOutputAppendOnly: a file native cannot truncate throws and keeps the default sink")
        func test_defaultOutputAppendOnly() throws {
            let fixture = try LoggingFixture()
            defer { withExtendedLifetime(fixture) {} }
            // Append-only (UF_APPEND): appending works, but native's truncating
            // open fails, so the SDK must reject it before native.
            let path = fixture.directory.appendingPathComponent("append-only.log").path
            try Data().write(to: URL(fileURLWithPath: path))
            let flagged = chflags(path, UInt32(UF_APPEND)) == 0
            defer { chflags(path, 0) }
            try #require(flagged)

            let collector = LogCollector()
            try SzLogging.setDefaultCallback(SzLogCallbackOptions(minLevel: .error), collector.add)
            let error = expectSzError(.badInput) { try SzLogging.setDefaultOutput(.file(path)) }
            #expect(error?.message.contains("append-only.log") == true)
            fixture.emitError("append-only-kept")
            #expect(collector.matching("append-only-kept").count == 1, "the default callback still receives")
        }
        #endif
    }
}
