import CoreGraphics
import EmulsionCore
import EmulsionKit
import Foundation

extension RenderService {
    /// The preview a lab screen shows for `render` (MOV-179): `image(_:_:maxDimension:variant:)` with `render.variant`.
    public nonisolated func image(
        _ url: URL, _ adjustments: Adjustments, maxDimension: CGFloat, render: LabRender
    ) async throws -> CGImage {
        try await image(url, adjustments, maxDimension: maxDimension, variant: render.variant)
    }

    /// `refinableImage(_:_:maxDimension:variant:)` with `render.variant`.
    public nonisolated func refinableImage(
        _ url: URL, _ adjustments: Adjustments, maxDimension: CGFloat, render: LabRender
    ) async throws -> (image: CGImage, refinement: Task<Void, Never>?) {
        try await refinableImage(url, adjustments, maxDimension: maxDimension, variant: render.variant)
    }
}
