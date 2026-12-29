import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

struct RenderServiceViewfinderPreparationTests {
    /// Returning to the camera while a capture is saved to Photos: the shutter waits for this call.
    @Test func aPreparedViewfinderDoesNotWaitForAnExport() async throws {
        let service = await TestLibrary().renderService
        try await service.prepareViewfinder()
        let started = AsyncStream.makeStream(of: Void.self)
        let finish = DispatchSemaphore(value: 0)
        let threads = OwnThreads()
        let export = Task(executorPreference: threads) {
            await service.occupy(started: started.continuation, until: finish)
        }
        try await withTaskExecutorPreference(threads) {
            for await _ in started.stream { break }
            try await service.prepareViewfinder()
            finish.signal()
        }
        #expect(await export.value == .success, "prepared while the export still ran")
    }
}

extension RenderService {
    /// Holds the actor as a full-size export does; times out if the test waits for it.
    fileprivate func occupy(started: AsyncStream<Void>.Continuation, until finish: DispatchSemaphore) -> DispatchTimeoutResult {
        started.yield()
        return finish.wait(timeout: .now() + .seconds(5))
    }
}
