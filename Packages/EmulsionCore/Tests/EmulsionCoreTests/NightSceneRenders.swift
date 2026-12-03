import CoreImage
import CryptoKit
import EmulsionFixtures
import Foundation

@testable import EmulsionCore

/// A fixed synthetic night scene and its 8-bit renders with the night looks, hashed, so a change to the render without a
/// highlight energy map shows up as a different hash (MOV-158). Self-contained: it must build at the MOV-148 base too.
enum NightSceneRenders {
    static let width = 480
    static let height = 320
    static let clipLevel = 2.0

    /// Dark ground with three clipped lamps, a clipped tube and a lit, unclipped patch.
    static var negative: Negative {
        let image = Fixtures.image(width: width, height: height, space: Fixtures.linearSRGB) { x, y in
            let lamps: [(x: Double, y: Double, r: Double)] = [(90, 200, 3), (240, 120, 8), (390, 230, 16)]
            if lamps.contains(where: { hypot(Double(x) - $0.x, Double(y) - $0.y) <= $0.r }) {
                return SIMD3(repeating: Float(clipLevel))
            }
            if (40..<44).contains(x) && (60..<260).contains(y) { return SIMD3(Float(clipLevel), Float(0.95 * clipLevel), 1.6) }
            if (300..<360).contains(x) && (40..<90).contains(y) { return SIMD3(0.9, 0.8, 0.6) }
            return SIMD3(0.012, 0.010, 0.009) * Float(1 + Double(x) / Double(width))
        }
        return Negative(image: image, contract: .sceneReferred, clipLevel: clipLevel)
    }

    static var looks: [(name: String, adjustments: Adjustments)] {
        var defaultLook = Adjustments()
        defaultLook.seed = 7
        var nightGlow = CuratedLooks.nightGlow
        nightGlow.seed = 7
        var tungsten800 = CuratedLooks.tungsten800
        tungsten800.seed = 7
        return [("default", defaultLook), ("night-glow", nightGlow), ("tungsten-800", tungsten800)]
    }

    /// The render's 8-bit Display P3 bytes (`Renderer.cgImage`, the path exports and thumbnails take).
    static func bytes(_ negative: Negative, _ adjustments: Adjustments) throws -> Data {
        let renderer = EmulsionTestCase.sharedRenderer
        let cg = try renderer.cgImage(try renderer.render(negative, adjustments))
        guard let data = cg.dataProvider?.data as Data? else { throw EmulsionError.renderFailed }
        return data
    }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
