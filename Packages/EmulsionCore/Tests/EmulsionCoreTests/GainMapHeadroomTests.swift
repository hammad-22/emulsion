import CoreImage
import EmulsionFixtures
import Foundation
import ImageIO
import Testing
import simd

@testable import EmulsionCore

/// The gain-map reader on synthetic HEIC and JPEG files written by Core Image, ImageIO and (for
/// Apple's own format) by hand from Apple's published decoding.
struct GainMapHeadroomTests {
    struct GainMapFile: CustomTestStringConvertible, Sendable {
        enum Source: Sendable {
            case iso(GainMapFixtures.ISOEncoder)
            case apple
        }
        let source: Source
        let container: GainMapFixtures.Container
        var testDescription: String { "\(source) \(container)" }
        var kind: GainMapHeadroom.Kind { if case .apple = source { .apple } else { .iso } }

        func data(orientation: CGImagePropertyOrientation = .up) -> Data? {
            switch source {
            case .iso(let encoder): GainMapFixtures.isoGainMap(container, encoder: encoder, orientation: orientation)
            case .apple: GainMapFixtures.appleGainMap(container, orientation: orientation)
            }
        }

        static func all(_ sources: [Source]) -> [GainMapFile] {
            sources.flatMap { source in GainMapFixtures.Container.allCases.map { GainMapFile(source: source, container: $0) } }
        }
    }

    static let everyFile = GainMapFile.all([.iso(.coreImage), .iso(.imageIO), .apple])
    /// Files whose SDR base is the scene clipped at white, so ratios are the nominal levels and
    /// the field's ratio is exactly 1 (ImageIO's encoder tone-maps the base instead).
    static let clippedBaseFiles = GainMapFile.all([.iso(.coreImage), .apple])
    /// Files that can carry an EXIF orientation (Core Image's encoder writes none).
    static let orientableFiles = GainMapFile.all([.iso(.imageIO), .apple])

    private static func read(_ file: GainMapFile, orientation: CGImagePropertyOrientation = .up) throws -> GainMapHeadroom {
        let data = try #require(file.data(orientation: orientation))
        return try #require(try GainMapHeadroom.read(from: data))
    }

    private static func value(_ image: CIImage, at point: (x: Int, y: Int)) -> SIMD3<Double> {
        Fixtures.linear(image.cropped(to: CGRect(x: point.x, y: point.y, width: 1, height: 1)))[0]
    }

    private static var measuredPoints: [(level: Double, point: (x: Int, y: Int))] {
        GainMapFixtures.patchLevels.indices.map { (GainMapFixtures.patchLevels[$0], GainMapFixtures.patchCenter($0)) }
            + [(GainMapFixtures.fieldLevel, GainMapFixtures.fieldPoint)]
    }

    @Test func photosWithoutAGainMapReadAsNil() throws {
        for container in GainMapFixtures.Container.allCases {
            let data = try #require(GainMapFixtures.withoutGainMap(container))
            #expect(try GainMapHeadroom.read(from: data) == nil, "\(container)")
        }
        let dng = SyntheticDNG(
            mosaic: .linearRGB, width: 64, height: 32, asShotNeutral: [1, 1, 1], cameraFromXYZ: matrix_identity_double3x3)
        #expect(try GainMapHeadroom.read(from: dng.data { _, _ in [0.2, 0.2, 0.2] }) == nil)
    }

    /// Checked against HDR ÷ SDR measured here from the two renditions, independent of the encoder.
    @Test(arguments: everyFile) func ratioAgreesWithBothRenditions(_ file: GainMapFile) throws {
        let data = try #require(file.data())
        let sdr = try #require(CIImage(data: data, options: [.applyOrientationProperty: true, .toneMapHDRtoSDR: true]))
        let hdr = try #require(CIImage(data: data, options: [.applyOrientationProperty: true, .expandToHDR: true]))
        let headroom = try #require(try GainMapHeadroom.read(from: data))
        #expect(headroom.kind == file.kind)
        #expect(headroom.ratio.extent == sdr.extent)
        for (level, point) in Self.measuredPoints {
            let measured = Self.value(hdr, at: point) / Self.value(sdr, at: point)
            let read = Self.value(headroom.ratio, at: point)
            print("\(file.testDescription): scene \(level)× → ratio \(read.x) (renditions \(measured.x))")
            #expect(abs(read.x / measured.x - 1) < 0.02, "\(file.testDescription) at \(level)×")
            #expect(abs(read.y - read.x) < 1e-3 && abs(read.z - read.x) < 1e-3)
        }
    }

    /// Measured: 1.6% off at worst (Core Image, 8×).
    @Test(arguments: clippedBaseFiles) func clippedBaseGivesTheNominalRatios(_ file: GainMapFile) throws {
        let headroom = try Self.read(file)
        for (i, level) in GainMapFixtures.patchLevels.enumerated() {
            let ratio = Self.value(headroom.ratio, at: GainMapFixtures.patchCenter(i)).x
            #expect(abs(ratio / level - 1) < 0.05, "\(level)×: \(ratio)")
        }
    }

    @Test(arguments: clippedBaseFiles) func fieldBelowWhiteReadsOne(_ file: GainMapFile) throws {
        let ratio = Self.value(try Self.read(file).ratio, at: GainMapFixtures.fieldPoint)
        #expect(simd_reduce_max(abs(ratio - 1)) < 1e-3, "\(ratio)")
    }

    @Test(arguments: everyFile) func headroomIsTheEncodedThreeStops(_ file: GainMapFile) throws {
        let stops = try Self.read(file).headroomStops
        #expect(abs(stops - GainMapFixtures.headroomStops) < 0.01, "\(stops)")
    }

    @Test(arguments: everyFile) func onlyTheBrightestPatchIsSaturated(_ file: GainMapFile) throws {
        let saturated = try Self.read(file).saturated
        for (level, point) in Self.measuredPoints {
            let expected: Double = level == GainMapFixtures.patchLevels.last ? 1 : 0
            #expect(Self.value(saturated, at: point) == SIMD3(repeating: expected), "\(level)×")
        }
    }

    @Test(arguments: orientableFiles) func ratioFollowsTheExifOrientation(_ file: GainMapFile) throws {
        let upright = try Self.read(file).ratio
        let rotated = try Self.read(file, orientation: .right).ratio
        #expect(rotated.extent == CGRect(x: 0, y: 0, width: GainMapFixtures.height, height: GainMapFixtures.width))
        let expected = Fixtures.linear(upright.oriented(.right))
        let actual = Fixtures.linear(rotated)
        #expect(expected.count == actual.count)
        let worst = zip(expected, actual).map { simd_reduce_max(abs($0 - $1)) }.max() ?? .infinity
        #expect(worst < 1e-3, "\(worst)")
    }
}
