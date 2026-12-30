import CoreImage
import EmulsionFixtures
import Testing
import simd

@testable import EmulsionCore

/// A half-transparent pixel keeps the color of the opaque one and its own alpha (MOV-101).
struct TranslucentPixelTests {
    private static let codes: [SIMD3<Float>] = [
        [0.42, 0.42, 0.42], [0.62, 0.40, 0.35], [0.35, 0.55, 0.40], [0.38, 0.42, 0.66], [0.75, 0.72, 0.50],
    ]
    private static let alpha: Float = 0.5
    /// Float rounding of a division by alpha, relative to the largest light in the row.
    private static let tolerance: Float = 1e-4

    @Test(arguments: InputColorSpace.allCases)
    func encodedInputDecodesToTheSameLight(space: InputColorSpace) throws {
        let developer = EmulsionTestCase.sharedRenderer.developer
        try expectSameColor { try developer.workingLight(fromEncoded: $0, as: space, range: .full) }
    }

    /// Such as a frame whose unused fourth byte is 0. Dividing its codes by alpha would overflow the log curves to NaN,
    /// which halation spreads.
    @Test(arguments: InputColorSpace.allCases)
    func colorWithoutAlphaDecodesToNothing(space: InputColorSpace) throws {
        let pixels = Self.codes.map { SIMD4($0, 0) }
        let light = try EmulsionTestCase.sharedRenderer.developer.workingLight(
            fromEncoded: Self.row(pixels), as: space, range: .full)
        for pixel in Self.rgba(light) { #expect(pixel == .zero) }
    }

    /// Straight-alpha codes, or a padding byte that isn't quite 0: brighter than their alpha allows.
    @Test(arguments: InputColorSpace.allCases, [1e-5, 1 / 255, 0.05, 0.6] as [Float])
    func colorBeyondItsAlphaFitsHalfFloat(space: InputColorSpace, alpha: Float) throws {
        let light = try EmulsionTestCase.sharedRenderer.developer.workingLight(
            fromEncoded: Self.row((Self.codes.dropLast() + [[1, 0, 0]]).map { SIMD4($0, alpha) }), as: space, range: .full)
        for pixel in Self.rgba(light) {
            #expect((0..<4).allSatisfy { abs(pixel[$0]) <= Float(Float16.greatestFiniteMagnitude) }, "\(pixel)")
        }
    }

    @Test(arguments: [InputColorSpace.appleLog, .sLog3SGamut3Cine, .displayP3], Look.allCases)
    func encodedInputPrintsTheSameColor(space: InputColorSpace, look: Look) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        try expectSameColor {
            try renderer.render(renderer.developer.scene(fromEncoded: $0, as: space, range: .full), look.adjustments)
        }
    }

    enum Look: CaseIterable {
        case plain, halated, tungsten, paper, edited

        var adjustments: Adjustments {
            var a = Adjustments.neutral
            switch self {
            case .plain: break
            case .halated: a.halation = 0.5
            case .tungsten: a.stock = .tungsten
            case .paper: a.printMaterial = .paper
            case .edited: (a.highlights, a.shadows, a.scanToning, a.lightLeak) = (0.5, 0.5, 0.5, 0.5)
            }
            return a
        }
    }

    private func expectSameColor(_ output: (CIImage) throws -> CIImage) throws {
        let opaque = Self.rgba(try output(Self.row(Self.codes.map { SIMD4($0, 1) })))
        let translucent = Self.rgba(try output(Self.row(Self.codes.map { SIMD4($0 * Self.alpha, Self.alpha) })))
        let limit = Self.tolerance * max(1, opaque.map { max($0.x, $0.y, $0.z) }.max() ?? 1)
        for (expected, actual) in zip(opaque, translucent) {
            #expect(expected.w == 1)
            #expect(abs(actual.w - Self.alpha) < Self.tolerance, "alpha \(actual.w)")
            let color = actual / actual.w
            for c in 0..<3 { #expect(abs(color[c] - expected[c]) < limit, "channel \(c): \(color) not \(expected)") }
        }
    }

    /// Premultiplied code values, as Core Image holds them, with no color matching.
    private static func row(_ pixels: [SIMD4<Float>]) -> CIImage {
        CIImage(
            bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: pixels.count * MemoryLayout<SIMD4<Float>>.stride,
            size: CGSize(width: pixels.count, height: 1), format: .RGBAf, colorSpace: nil)
    }

    /// On the CPU: the suite's GPU contexts stay the shared renderer's and the fixtures' (MOV-127).
    private static let readback = CIContext(options: [
        .workingColorSpace: Fixtures.linearSRGB, .workingFormat: CIFormat.RGBAf, .useSoftwareRenderer: true,
    ])

    private static func rgba(_ image: CIImage) -> [SIMD4<Float>] {
        var pixels = [SIMD4<Float>](repeating: .zero, count: codes.count)
        let bounds = CGRect(x: 0, y: 0, width: codes.count, height: 1)
        readback.render(
            image, toBitmap: &pixels, rowBytes: codes.count * 16, bounds: bounds, format: .RGBAf, colorSpace: Fixtures.linearSRGB)
        return pixels
    }
}
