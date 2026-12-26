import Foundation
import Testing

/// Runs each job on a new thread, for tests that hold an actor: on the shared pool a held thread is one of three on CI, and a
/// task can wait most of a minute behind the other tests.
final class OwnThreads: TaskExecutor {
    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        Thread.detachNewThread { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}

/// Runs a test, and the actors it calls, on `OwnThreads`. Tests that export HEIC need it: in the Simulator the encoder holds its
/// thread until another is free, so on CI's three shared threads a few at once never finish. Unstructured tasks don't inherit it.
struct OwnThreadsTrait: TestTrait, SuiteTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await withTaskExecutorPreference(OwnThreads()) { try await function() }
    }
}

extension Trait where Self == OwnThreadsTrait {
    static var ownThreads: Self { Self() }
}
