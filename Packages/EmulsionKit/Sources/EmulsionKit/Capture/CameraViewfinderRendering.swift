import CoreGraphics
import EmulsionCore

protocol CameraViewfinderRendering: Sendable {
    func prepareViewfinder() async throws
    func viewfinderImage(_ frame: CameraFrame, _ adjustments: Adjustments, maxDimension: CGFloat) async throws -> CGImage
    func recipePreviews(_ frame: CameraFrame, recipes: [Recipe]) async throws -> [Recipe.ID: CGImage]
}

extension RenderService: CameraViewfinderRendering {}
