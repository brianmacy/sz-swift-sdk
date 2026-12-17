import Synchronization

/// One log callback as native `user_data`: a permanent object, so every
/// pointer native holds stays valid for the process lifetime.
///
/// Native 4.5.0 never says when it is done with a `user_data`:
/// `SzLogging_unregisterCallback` returns `void`, does not wait for callbacks
/// running on other threads, and removes nothing once static destruction has
/// begun. So a shell is retained once (``permanent(_:)``) and never released,
/// a few dozen bytes per registration. Only the callback it owns, and what that
/// captures, is released: once the shell is deactivated and idle.
///
/// ## Exactly one release, never while running
///
/// One atomic word, `state`, holds both facts: bit 0 is `deactivatedBit`, and
/// the number of invocations in flight is kept in steps of 2. An invocation
/// adds 2, runs the callback only if the value it replaced lacks the bit, and
/// subtracts 2; if the value its subtraction replaced was exactly
/// `2 | deactivatedBit`, it tries the take. ``deactivate()`` sets the bit;
/// ``releaseIfIdle()`` tries the take only if it loads exactly
/// `deactivatedBit` (deactivated, none in flight). Every operation is on this
/// one word, so all of them share one modification order.
///
/// - Never while running: an invocation that runs the callback made its +2
///   before the bit was set, and stays counted until its −2. Every value
///   between the bit being set and that −2 has a count of at least 1, so no
///   load reads `deactivatedBit` and no other −2 replaces `2 | deactivatedBit`
///   until the running invocation has returned.
/// - Never used after: every +2 after the bit is set replaces a value with
///   the bit and skips the callback.
/// - Not kept while idle: after the bit is set, either ``releaseIfIdle()``
///   loads a count of 0, or a later −2 brings the count to 0 and replaces
///   `2 | deactivatedBit`.
/// - Exactly once: both paths may try; the take swaps the callback out under
///   a mutex, so one party gets it and every other party gets `nil`.
final class LogCallbackShell: Sendable {
    private static let deactivatedBit = 1
    private static let oneInFlight = 2

    private let callback: Mutex<SzLogCallback?>
    private let state = Atomic(0)

    private init(_ callback: @escaping SzLogCallback) {
        self.callback = Mutex(callback)
    }

    /// A new shell, retained once for native and never released.
    static func permanent(_ callback: @escaping SzLogCallback) -> LogCallbackShell {
        let shell = LogCallbackShell(callback)
        _ = Unmanaged.passRetained(shell)
        return shell
    }

    /// The pointer native holds: the permanent shell, unretained.
    var userData: UnsafeMutableRawPointer {
        Unmanaged.passUnretained(self).toOpaque()
    }

    /// Whether invocations still run the callback.
    var isActive: Bool {
        state.load(ordering: .sequentiallyConsistent) & Self.deactivatedBit == 0
    }

    /// Whether the callback (and what it captures) has been released.
    var isReleased: Bool {
        callback.withLock { $0 == nil }
    }

    /// Runs the callback with the record `makeRecord` builds, unless the shell
    /// is deactivated or `makeRecord` returns `nil`.
    func invoke(_ makeRecord: () -> SzLogRecord?) {
        let entered = state.add(Self.oneInFlight, ordering: .sequentiallyConsistent).oldValue
        if entered & Self.deactivatedBit == 0,
            let callback = callback.withLock({ $0 }),
            let record = makeRecord()
        {
            LogCallbackDepth.during { callback(record) }
        }
        let left = state.subtract(Self.oneInFlight, ordering: .sequentiallyConsistent).oldValue
        if left == Self.oneInFlight | Self.deactivatedBit {
            // Still on native's logging thread, inside its sink iteration: a
            // capture's deinit must see itself inside a callback, so it cannot
            // make native rebuild the sink list (unregister) under that thread.
            LogCallbackDepth.during { takeAndDrop() }
        }
    }

    /// Stops invocations from running the callback. Follow it with
    /// ``releaseIfIdle()``.
    func deactivate() {
        state.bitwiseOr(Self.deactivatedBit, ordering: .sequentiallyConsistent)
    }

    /// Deactivates and releases the callback once idle: for a shell native
    /// no longer reaches through the SDK (a refused registration, a replaced
    /// default callback).
    func retire() {
        deactivate()
        releaseIfIdle()
    }

    /// Releases the callback if the shell is deactivated and no invocation is
    /// in flight; otherwise the last invocation to finish releases it.
    func releaseIfIdle() {
        if state.load(ordering: .sequentiallyConsistent) == Self.deactivatedBit {
            takeAndDrop()
        }
    }

    /// Takes the callback, if no other party has, and drops it after the
    /// mutex is unlocked.
    private func takeAndDrop() {
        _ = callback.withLock { $0.take() }
    }
}

/// The SDK's one process-wide lock over the native logging calls that read
/// or change the sink list.
///
/// Native 4.5.0 locks its registry only while adding or removing a
/// registration. `SzLogging_setDefaultCallback` and `setDefaultOutput` replace
/// the default sink (`sinks[0]`), and `setDefaultFormatter` replaces its
/// formatter, without that lock; `setLogLevel` reads the sink list and sets
/// atomic levels. Serializing all of them keeps two application threads from
/// racing each other inside native. (It cannot stop native's own logging
/// threads from reading the list; that is the 4.5.0 usage rule.)
///
/// No callback runs under it, with one exception: on a native failure path,
/// native may log on the calling thread during a locked call, and that
/// callback may call ``SzLogging/setDefaultLogLevel(_:)``. The thread already
/// holds the lock then, so a nested ``run(_:)`` runs its body directly
/// instead of deadlocking.
enum LoggingLock {
    private static let mutex = Locked(())
    private static let holder = ThreadDepth()

    /// Runs `body` holding the lock, or directly if this thread holds it.
    static func run<T, E: Error>(_ body: () throws(E) -> T) throws(E) -> T {
        if holder.isInside {
            return try body()
        }
        return try mutex.withLock { (_) throws(E) -> T in
            try holder.during(body)
        }
    }
}

/// The shell native currently holds as the default sink's callback, if any.
/// Read and replaced only under ``LoggingLock``.
enum DefaultSinkCallback {
    private static let current = Mutex<LogCallbackShell?>(nil)

    /// Records `shell` as the default sink's callback and returns the one it
    /// replaced, for the caller to retire outside the lock.
    static func replace(with shell: LogCallbackShell?) -> LogCallbackShell? {
        current.withLock { current in
            defer { current = shell }
            return current
        }
    }
}
