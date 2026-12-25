import CoreGraphics
import QuartzCore

/// `AVCameraSource` on device, `MockCameraSource` elsewhere. See Packages/EmulsionKit/NOTES.md, "CameraSource".
public protocol CameraSource: Sendable {
    func frames() -> AsyncStream<CameraFrame>
    func events() -> AsyncStream<CameraEvent>
    func start(lens: CameraLens) async throws(CameraError) -> CameraCapabilities
    func stop() async
    func select(_ lens: CameraLens, zoomFactor: Double) async throws(CameraError) -> CameraCapabilities
    /// Switches to the best camera pointing the other way.
    func switchCamera() async throws(CameraError) -> CameraCapabilities
    /// The viewfinder's directions, replacing a front camera they turn away (`CameraRoster.replacement`). Nil while the
    /// camera has no lens.
    func follow(_ directions: CameraDirections) async -> CameraCapabilities?
    func readExposure() async -> CameraExposure?
    func changeExposure(_ change: CameraExposure.Change) async throws(CameraError) -> CameraCapabilities
    /// `framePoint` is 0…1 of the upright frame as displayed, top-left origin.
    func focusAndExpose(at framePoint: CGPoint) async
    /// One frame in `format` (throws `rawUnsupported` if the active lens doesn't offer it), exactly as without dark
    /// frames; then `highlightBracket`'s dark frames when the camera can take them (never with flash: it lights only the
    /// main frame). A dark frame that fails never fails the photo: the report says why.
    func capture(
        _ resolution: AppSettings.Resolution, format: RAWFormat, flashMode: CameraFlashMode, highlightBracket: HighlightBracket
    ) async throws(CameraError) -> CapturedPhoto
    /// Read now; nil while the camera has no lens.
    func darkFrameCapabilities() async -> DarkFrameCapabilities?
    func attachViewfinder(_ layer: ViewfinderLayer) async
}

/// `@unchecked Sendable` is safe: only the rotation coordinator uses the layer, weakly, on main.
public struct ViewfinderLayer: @unchecked Sendable {
    public weak var layer: CALayer?

    public init(_ layer: CALayer) {
        self.layer = layer
    }
}
