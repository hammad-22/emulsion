import CoreGraphics
import EmulsionCore
import Testing

@testable import EmulsionKit

@MainActor
enum CameraTestSupport {
    /// A bounded number of turns, not a wall-clock wait (MOV-138).
    static func settle(until condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() { await Task.yield() }
    }
}

/// Holds a `MockCameraSource` capture in flight until released.
struct ShutterHold {
    let gate: MockCameraSource.CaptureGate
    private let started: AsyncStream<Void>
    private let releases: AsyncStream<Void>.Continuation

    init() {
        let (started, startedContinuation) = AsyncStream.makeStream(of: Void.self)
        let (release, releaseContinuation) = AsyncStream.makeStream(of: Void.self)
        gate = MockCameraSource.CaptureGate(started: startedContinuation, release: release)
        self.started = started
        releases = releaseContinuation
    }

    func waitUntilCaptureStarts() async {
        for await _ in started { break }
    }

    func release() {
        releases.yield()
    }
}

/// Keeps a camera starting, its source already running, until released.
final class PreparationHold: CameraViewfinderRendering {
    let renderer: RenderService
    private let (preparing, preparingContinuation) = AsyncStream.makeStream(of: Void.self)
    private let (releases, releasesContinuation) = AsyncStream.makeStream(of: Void.self)

    init(renderer: RenderService) {
        self.renderer = renderer
    }

    func waitUntilPreparing() async {
        for await _ in preparing { break }
    }

    /// Later preparations don't wait.
    func release() {
        releasesContinuation.finish()
    }

    func prepareViewfinder() async throws {
        preparingContinuation.yield()
        for await _ in releases {}
    }

    func viewfinderImage(_ frame: CameraFrame, _ adjustments: Adjustments, maxDimension: CGFloat) async throws -> CGImage {
        try await renderer.viewfinderImage(frame, adjustments, maxDimension: maxDimension)
    }

    func recipePreviews(_ frame: CameraFrame, recipes: [Recipe]) async throws -> [Recipe.ID: CGImage] {
        try await renderer.recipePreviews(frame, recipes: recipes)
    }
}
