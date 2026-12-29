import CoreGraphics
import EmulsionCore
import Testing

@testable import EmulsionKit

@MainActor
struct CameraDirectionTests {
    private nonisolated static let rear = MockCameraSource.rearCamera
    private nonisolated static let outer = CameraIdentity(id: "outer", isFront: true)
    private nonisolated static let inner = CameraIdentity(id: "inner", isFront: true)
    // The three configurations in Apple's "Choosing a camera by the direction it faces".
    private nonisolated static let closed = CameraDirections(toward: [outer], away: [rear])
    private nonisolated static let open = CameraDirections(toward: [inner], away: [rear, outer])
    private nonisolated static let turnedAround = CameraDirections(toward: [rear, outer], away: [inner])

    private static func duo() -> MockCameraSource { MockCameraSource(frontCameras: [outer, inner]) }

    private func running(_ source: MockCameraSource, in library: TestLibrary, seeing directions: CameraDirections) async -> CameraModel {
        let model = library.camera(source)
        await model.start()
        await follow(directions, on: model)
        return model
    }

    private func follow(_ directions: CameraDirections, on model: CameraModel) async {
        model.follow(directions)
        await model.directionChange?.value
    }

    @Test func positionDecidesUntilTheViewReports() {
        #expect(!CameraDirections.byPosition.facesViewer(Self.rear))
        #expect(CameraDirections.byPosition.facesViewer(Self.inner))
        #expect(Self.turnedAround.facesViewer(Self.rear))
        #expect(!Self.turnedAround.facesViewer(Self.inner))
    }

    @Test(arguments: [(closed, outer), (open, inner), (turnedAround, inner)])
    func switchingFromTheRearPicksTheCameraPointingTheOtherWay(directions: CameraDirections, expected: CameraIdentity) async {
        let library = TestLibrary()
        let model = await running(Self.duo(), in: library, seeing: directions)

        await model.switchCamera()

        #expect(model.capabilities?.camera == expected)
        #expect(model.capabilities?.lenses.count == 1)
        #expect(model.flashMode == .off)
        await model.switchCamera()
        #expect(model.capabilities?.camera == Self.rear)
        #expect(model.capabilities?.lens == .wide)
    }

    @Test func aSelfieFollowsTheFold() async {
        let library = TestLibrary()
        let model = await running(Self.duo(), in: library, seeing: Self.closed)
        await model.switchCamera()
        #expect(model.capabilities?.camera == Self.outer)

        await follow(Self.open, on: model)
        #expect(model.capabilities?.camera == Self.inner)
        #expect(model.facesViewer)

        await follow(Self.turnedAround, on: model)
        #expect(model.capabilities?.camera == Self.rear, "the rear lenses are the best that point at the viewer")
        #expect(model.facesViewer)
    }

    /// The closed phone lists no direction for its covered inner camera.
    @Test func closingThePhoneLeavesTheCoveredInnerCamera() async {
        let library = TestLibrary()
        let model = await running(Self.duo(), in: library, seeing: Self.open)
        await model.switchCamera()
        #expect(model.capabilities?.camera == Self.inner)

        await follow(Self.closed, on: model)

        #expect(model.capabilities?.camera == Self.outer)
        #expect(model.facesViewer)
    }

    @Test func aSingleDisplayNeverListsItsFrontCamera() {
        let directions = CameraDirections(toward: [], away: [Self.rear])
        #expect(directions.facesViewer(MockCameraSource.frontCamera))
    }

    @Test func theRearLensesStayInReachOfAFrontCameraPointingAway() async {
        let library = TestLibrary()
        let source = MockCameraSource(frontCameras: [Self.outer, Self.inner], camerasWithoutRAW: [Self.inner])
        let model = await running(source, in: library, seeing: Self.closed)
        await model.switchCamera()

        await follow(Self.open, on: model)
        #expect(model.error == .rawUnsupported)
        #expect(model.capabilities?.camera == Self.outer)
        #expect(!model.facesViewer)

        #expect(model.canSwitchCamera)
        await model.switchCamera()
        #expect(model.capabilities?.camera == Self.rear)
    }

    @Test func rearLensesStayThroughEveryFold() async {
        let library = TestLibrary()
        let model = await running(Self.duo(), in: library, seeing: Self.closed)
        await model.select(.telephoto)

        for directions in [Self.open, Self.turnedAround, Self.closed] {
            await follow(directions, on: model)
            #expect(model.capabilities?.camera == Self.rear)
            #expect(model.capabilities?.lens == .telephoto)
            #expect(model.facesViewer == (directions == Self.turnedAround))
        }
    }

    @Test func aChosenFrontCameraPointingAwayIsKept() async {
        let library = TestLibrary()
        let model = await running(Self.duo(), in: library, seeing: Self.turnedAround)
        await model.switchCamera()

        await follow(Self.turnedAround, on: model)

        #expect(model.capabilities?.camera == Self.inner)
        #expect(!model.facesViewer)
    }

    @Test func aFoldDuringAPhotoWaitsForIt() async throws {
        let library = TestLibrary()
        let hold = ShutterHold()
        let source = MockCameraSource(captureGate: hold.gate, frontCameras: [Self.outer, Self.inner])
        let model = await running(source, in: library, seeing: Self.closed)
        await model.switchCamera()
        let photo = Task { await model.capture() }
        await hold.waitUntilCaptureStarts()

        model.follow(Self.open)
        // The change was queued first, so it is now waiting for the photo; one that didn't wait has reached the source.
        await Task {}.value
        #expect(try await source.select(.ultraWide, zoomFactor: 1).camera == Self.outer)
        #expect(model.capabilities?.camera == Self.outer)

        hold.release()
        await photo.value
        await model.directionChange?.value
        #expect(model.lastCapture != nil)
        #expect(model.capabilities?.camera == Self.inner)
    }

    @Test func aFoldBeforeTheCameraStartsIsFollowedOnceItRuns() async {
        let library = TestLibrary()
        let model = library.camera(Self.duo())
        model.follow(Self.turnedAround)

        await model.start()
        await model.directionChange?.value

        #expect(model.facesViewer)
        await model.switchCamera()
        #expect(model.capabilities?.camera == Self.inner)
    }

    @Test func aCameraWithoutRAWIsOfferedOnlyOnce() async {
        let library = TestLibrary()
        let model = await running(MockCameraSource(camerasWithoutRAW: [MockCameraSource.frontCamera]), in: library, seeing: .byPosition)
        #expect(model.canSwitchCamera)

        await model.switchCamera()

        #expect(model.error == .rawUnsupported)
        #expect(model.capabilities?.camera == Self.rear)
        #expect(!model.canSwitchCamera)
        await follow(.byPosition, on: model)
        #expect(!model.canSwitchCamera, "a fold doesn't give it RAW")
    }

    @Test func aSingleCameraOffersNoSwitch() async {
        let library = TestLibrary()
        let model = await running(MockCameraSource(frontCameras: []), in: library, seeing: .byPosition)

        #expect(!model.canSwitchCamera)
    }

    @Test func theSecondDisplayShowsTheViewfindersOwnImages() async throws {
        let library = TestLibrary()
        let model = library.camera()
        var viewfinder = model.viewfinderImages(maxDimension: 128).makeAsyncIterator()
        var companion = model.companionImages().makeAsyncIterator()
        await model.start()
        defer { Task { await model.stop() } }

        let shown = try #require(await viewfinder.next())
        let mirrored = try #require(await companion.next())

        #expect(shown.image.width == mirrored.image.width)
        #expect(!shown.isMirrored(in: Self.open), "seen from the inner display the rear lenses point away")
        #expect(mirrored.isMirrored(in: Self.turnedAround), "seen from the outer display they point at the viewer")
    }

    @Test func theOuterDisplayPreviewIsOnUntilTurnedOff() {
        let library = TestLibrary()
        #expect(library.settings.showsOuterDisplayPreview)

        library.settings.showsOuterDisplayPreview = false

        #expect(!library.reopenedSettings().showsOuterDisplayPreview)
    }
}
