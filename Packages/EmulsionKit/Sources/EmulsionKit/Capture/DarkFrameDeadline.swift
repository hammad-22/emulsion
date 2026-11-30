import Synchronization

/// Bounds the wait for dark frames (MOV-158), so a dark-frame problem never delays or loses the main photo.
enum DarkFrameDeadline {
    /// Longer than any plausible dark-frame capture: at most two frames, each shorter than the main one at speed
    /// priority (well under a second each), plus restoring the exposure.
    static let timeout: Duration = .seconds(5)

    /// The work's result, or nil once `limit` passes first. The work isn't awaited after that: it is cancelled and
    /// may finish later (a late camera callback), and its result is dropped.
    static func result<T: Sendable>(within limit: Duration, of work: @escaping @Sendable () async -> T) async -> T? {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            let worker = Task { once.resume(returning: await work()) }
            Task {
                try? await Task.sleep(for: limit)
                if once.resume(returning: nil) { worker.cancel() }
            }
        }
    }

    /// Resumes its continuation the first time only.
    private final class ResumeOnce<T: Sendable>: Sendable {
        private let continuation: Mutex<CheckedContinuation<T?, Never>?>

        init(_ continuation: CheckedContinuation<T?, Never>) {
            self.continuation = Mutex(continuation)
        }

        @discardableResult
        func resume(returning value: T?) -> Bool {
            guard let continuation = continuation.withLock({ $0.take() }) else { return false }
            continuation.resume(returning: value)
            return true
        }
    }
}
