import CoreImage
import EmulsionFixtures
import ImageIO
import Testing
import UniformTypeIdentifiers
import XCTest
import simd

@testable import EmulsionCore

/// Shared renderer and measurement helpers for the engine tests.
class EmulsionTestCase: XCTestCase {
    static let sharedRenderer = try! Renderer()
    let p3 = Renderer.outputSpace

    var renderer: Renderer { Self.sharedRenderer }
    /// The renderer's kernels, for tests that run a stage on its own.
    static var kernels: Kernels { sharedRenderer.kernels }

    func render(_ scene: CIImage, _ a: Adjustments = .neutral) throws -> CIImage { try Self.render(scene, a) }
    static func render(_ scene: CIImage, _ a: Adjustments = .neutral, contract: InputContract = .sceneReferred) throws -> CIImage {
        try sharedRenderer.render(Negative(image: scene, contract: contract), a)
    }
    /// Encoded Display P3 values ×255, before 8-bit rounding.
    func codes(_ image: CIImage) -> [SIMD3<Double>] { Self.codes(image) }
    static func codes(_ image: CIImage) -> [SIMD3<Double>] {
        Fixtures.encodedFloats(image, space: Renderer.outputSpace).map { $0 * 255 }
    }
    /// Display P3 luminance.
    func luma(_ c: SIMD3<Double>) -> Double { Self.luma(c) }
    static func luma(_ c: SIMD3<Double>) -> Double { dot(c, FilmModel.p3Luminance) }
    func sd(_ v: [Double]) -> Double { Self.sd(v) }
    static func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(v.count) }
    /// Population standard deviation.
    static func sd(_ v: [Double]) -> Double {
        let m = mean(v)
        return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot()
    }
    /// Index of pixel (x, y) in a fixture's bottom-row-first pixel array.
    func pixel(x: Int, y: Int, width: Int) -> Int { Self.pixel(x: x, y: y, width: width) }
    static func pixel(x: Int, y: Int, width: Int) -> Int { y * width + x }
    /// Linear Display P3 → OKLab.
    func p3ToLab(_ p: SIMD3<Double>) -> SIMD3<Double> { Self.p3ToLab(p) }
    static func p3ToLab(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let m = simd_double3x3(rows: [
            SIMD3(1.2249401763, -0.2249401763, 0), SIMD3(-0.0420569547, 1.0420569547, 0),
            SIMD3(-0.0196375546, -0.0786360456, 1.0982736001),
        ])
        return Fixtures.toOKLab(m * p)
    }
    /// Writes `image` as a PNG, for opt-in proof renders.
    static func writePNG(_ image: CIImage, to url: URL) throws {
        let cgImage = try sharedRenderer.cgImage(image)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cgImage, nil)
        #expect(CGImageDestinationFinalize(destination))
    }
}

extension CuratedLooks {
    /// The curated "Tungsten 800" look's adjustments (MOV-148): the curated recipe on the tungsten stock. Stops the
    /// test run if there is none, rather than testing another look by mistake.
    static var tungsten800: Adjustments {
        guard let look = recipes.first(where: { $0.adjustments.stock == .tungsten }) else {
            fatalError("the curated looks have no Tungsten 800 (no recipe on the tungsten stock)")
        }
        return look.adjustments
    }

    /// The curated "Night Glow" look's adjustments: the curated film recipe with an unbacked negative on the standard stock.
    static var nightGlow: Adjustments {
        guard let look = recipes.first(where: { $0.adjustments.backing == .unbacked && $0.adjustments.stock == .standard }) else {
            fatalError("the curated looks have no Night Glow (no unbacked recipe on the standard stock)")
        }
        return look.adjustments
    }
}

/// SplitMix64 (Steele, Lea & Flood 2014): deterministic random numbers for test inputs.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
