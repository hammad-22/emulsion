import Foundation

/// Runs each job on a new thread, for tests that hold an actor: on the shared pool a held thread is one of three on CI, and a
/// task can wait most of a minute behind the other tests.
final class OwnThreads: TaskExecutor {
    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        Thread.detachNewThread { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
