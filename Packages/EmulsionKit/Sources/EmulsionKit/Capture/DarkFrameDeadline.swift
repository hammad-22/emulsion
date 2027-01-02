import Synchronization

/// Bounds the wait for dark frames (MOV-158), so a dark-frame problem never delays or loses the main photo, and for a whole
/// press (`CameraModel.photoTimeout`).
enum DarkFrameDeadline {
    /// Longer than any plausible dark-frame capture: at most two frames, each shorter than the main one at speed
    /// priority (well under a second each), plus restoring the exposure.
    static let timeout: Duration = .seconds(5)

    /// The work's result, or nil once `limit` passes first. The work isn't awaited after that: it is cancelled before the
    /// caller resumes (so it never acts after the caller has, e.g., restored the exposure), may finish later (a late
    /// camera callback), and its result is dropped.
    /// `beforeResumingAfterDeadline` runs just before the caller resumes with nil; for tests, nil in the app.
    static func result<T: Sendable>(
        within limit: Duration, beforeResumingAfterDeadline: (@Sendable () -> Void)? = nil,
        of work: @escaping @Sendable () async -> T
    ) async -> T? {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            let worker = Task {
                let value = await work()
                if once.claim() { once.resume(returning: value) }
            }
            Task {
                try? await Task.sleep(for: limit)
                guard once.claim() else { return }
                worker.cancel()
                beforeResumingAfterDeadline?()
                once.resume(returning: nil)
            }
        }
    }

    /// Resumes its continuation the first time only.
    private final class ResumeOnce<T: Sendable>: Sendable {
        private let continuation: Mutex<CheckedContinuation<T?, Never>?>

        init(_ continuation: CheckedContinuation<T?, Never>) {
            self.continuation = Mutex(continuation)
        }

        private let claimed = Mutex(false)

        /// Reserves the one resume for whichever of the work and the deadline comes first; false for the other.
        func claim() -> Bool {
            claimed.withLock { claimed in
                guard !claimed else { return false }
                claimed = true
                return true
            }
        }

        /// Resumes the continuation; called only after a successful `claim`.
        func resume(returning value: T?) {
            guard let continuation = continuation.withLock({ $0.take() }) else { return }
            continuation.resume(returning: value)
        }
    }
}
