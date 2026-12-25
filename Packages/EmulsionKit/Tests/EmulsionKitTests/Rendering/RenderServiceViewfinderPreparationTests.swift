import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

@Suite(.timeLimit(.minutes(1)))
struct RenderServiceViewfinderPreparationTests {
    /// Returning to the camera while a capture is saved to Photos: the shutter waits for this call.
    @Test func aPreparedViewfinderDoesNotWaitForAnExport() async throws {
        let service = await TestLibrary().renderService
        try await service.prepareViewfinder()
        let started = AsyncStream.makeStream(of: Void.self)
        let finish = DispatchSemaphore(value: 0)
        let export = Task { await service.occupy(started: started.continuation, until: finish) }
        for await _ in started.stream { break }

        try await service.prepareViewfinder()

        finish.signal()
        await export.value
    }
}

extension RenderService {
    /// Holds the actor as a full-size export does.
    fileprivate func occupy(started: AsyncStream<Void>.Continuation, until finish: DispatchSemaphore) {
        started.yield()
        finish.wait()
    }
}
