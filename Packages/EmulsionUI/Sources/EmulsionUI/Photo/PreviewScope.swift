import CoreGraphics
import EmulsionKit
import SwiftUI

/// A viewer's frame and its scope, published in the same main-actor update.
@MainActor @Observable public final class PreviewScope {
    public private(set) var image: CGImage?
    public private(set) var histogram: RGBHistogram?
    @ObservationIgnored private var order = RenderOrder()

    public init() {}

    func begin() -> Int { order.begin() }

    func present(_ image: CGImage, ticket: Int) async -> Bool {
        let histogram = try? await RGBHistogram.measure(image)
        guard order.shouldShow(ticket) else { return false }
        self.image = image
        self.histogram = histogram
        return true
    }
}

extension EnvironmentValues {
    /// Set only on the viewer that feeds an inspector, never on thumbnails.
    @Entry public var previewScope: PreviewScope? = nil
}
