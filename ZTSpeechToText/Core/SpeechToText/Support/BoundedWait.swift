import Foundation

/// Waits for an async operation, but never longer than a limit. The recognizer can take very long to
/// finish, or never answer, and the person is looking at a spinner meanwhile.
enum BoundedWait {
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var isClaimed = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !isClaimed else { return false }
            isClaimed = true
            return true
        }
    }

    /// Returns true when `operation` finished in time. After the limit it is left running, or cancelled
    /// when `cancelOnTimeout` is set.
    @discardableResult
    static func run(
        seconds: TimeInterval,
        cancelOnTimeout: Bool = false,
        operation: @escaping () async -> Void
    ) async -> Bool {
        let gate = Gate()
        return await withCheckedContinuation { continuation in
            let work = Task(priority: .userInitiated) {
                await operation()
                if gate.claim() { continuation.resume(returning: true) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                guard gate.claim() else { return }
                if cancelOnTimeout { work.cancel() }
                continuation.resume(returning: false)
            }
        }
    }
}
