import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// A RAW decoder kept alive for interactive white balance (MOV-137) matches a fresh develop.
struct RAWDecoderTests {
    static var developer: Developer { EmulsionTestCase.sharedRenderer.developer }

    static func file(_ mosaic: SyntheticDNG.Mosaic) -> Data {
        RAWDevelopChart.dng(
            mosaic, chart: CameraWhiteBalanceTests.chart, light: CameraWhiteBalanceTests.tungsten,
            taggedLight: CameraWhiteBalanceTests.d65, baselineStops: 0.5, profile: SyntheticDNG.Profile(gainTableGain: 4))
    }

    static let tungsten = CameraWhiteBalance(temperature: CameraWhiteBalanceTests.tungstenKelvin, tint: 0)
    static let whiteBalances: [CameraWhiteBalance?] = [
        nil, tungsten, CameraWhiteBalance(temperature: 4200, tint: 25), CameraWhiteBalance(temperature: 9000, tint: -40), nil,
    ]

    static func worstDifference(_ a: CIImage, _ b: CIImage) -> Double {
        zip(Fixtures.linear(a), Fixtures.linear(b)).map { abs($0 - $1).max() }.max() ?? .nan
    }

    // Measured tolerances, about 2× the worst on macOS 27.2: docs/CONSTANTS.md, "Test tolerances".
    static let backToAsShotTolerance = 2e-6
    /// Two developments of one file at one white balance, relative to the value: two half-float steps (2 × 2^-10).
    /// They are usually bit-identical, but under system load Apple's decode lands one or two steps apart (measured
    /// 6.1e-5 and 1.2e-4 near 0.06–0.25, MOV-166), so exact equality is not something the system guarantees.
    static let sameDevelopTolerance = 2.0 / 1024

    @Test(arguments: SyntheticDNG.Mosaic.allCases)
    func asShotIsTheUntouchedFilesNeutral(mosaic: SyntheticDNG.Mosaic) throws {
        let data = Self.file(mosaic)
        let untouched = try #require(CIRAWFilter(imageData: data, identifierHint: Developer.dngTypeIdentifier))
        Developer.bypassAppleRendering(untouched)
        let reference = Developer.normalized(try #require(untouched.outputImage))
        let decoder = try #require(try Self.developer.rawDecoder(data, maxDimension: nil, anchor: .none))

        #expect(Self.worstDifference(try decoder.decode(whiteBalance: nil).image, reference) == 0)
        let moved = try decoder.decode(whiteBalance: Self.tungsten)
        #expect(Self.worstDifference(moved.image, reference) > 0.1, "the white balance changes the develop")
        let back = Self.worstDifference(try decoder.decode(whiteBalance: nil).image, reference)
        #expect(back <= Self.backToAsShotTolerance, "back at as shot: \(back)")
    }

    @Test(arguments: SyntheticDNG.Mosaic.allCases, [nil, 256] as [CGFloat?])
    func everyWhiteBalanceMatchesADevelopFromTheFile(mosaic: SyntheticDNG.Mosaic, maxDimension: CGFloat?) throws {
        let data = Self.file(mosaic)
        let decoder = try #require(try Self.developer.rawDecoder(data, maxDimension: maxDimension))
        for whiteBalance in Self.whiteBalances {
            let kept = try decoder.negative(whiteBalance: whiteBalance)
            let fresh = try Self.developer.develop(data, maxDimension: maxDimension, whiteBalance: whiteBalance)
            let difference = RAWDevelopSupport.worstRelativeDifference(
                Fixtures.linear(kept.image), Fixtures.linear(fresh.image), floor: RAWDevelopSupport.halfFloatFloor)
            #expect(
                difference <= Self.sameDevelopTolerance,
                "white balance \(String(describing: whiteBalance)): \(difference), \(difference * 1024) half-float steps")
            #expect(kept.exposureAnchorStops == fresh.exposureAnchorStops)
            #expect(kept.asShotWhiteBalance == fresh.asShotWhiteBalance)
            #expect(kept.contract == .sceneReferred)
        }
    }

    @Test func theAnchorIsMeasuredOnceAndKeptAcrossWhiteBalances() throws {
        let decoder = try #require(try Self.developer.rawDecoder(Self.file(.bayerRGGB)))
        let anchor = decoder.exposureAnchorStops
        #expect(abs(anchor - 2) < 0.01, "a ×4 gain table is 2 stops, measured \(anchor)")
        #expect(try decoder.negative(whiteBalance: Self.tungsten).exposureAnchorStops == anchor)
        #expect(try decoder.negative().exposureAnchorStops == anchor)
    }

    @Test func aGivenAnchorIsUsedInsteadOfMeasuring() throws {
        let decoder = try #require(try Self.developer.rawDecoder(Self.file(.linearRGB), exposureAnchorStops: 1.25))
        #expect(decoder.exposureAnchorStops == 1.25)
        #expect(try decoder.negative().exposureAnchorStops == 1.25)
    }

    @Test func aPhotoThatIsNotRAWHasNoDecoderOrAsShotWhiteBalance() throws {
        let jpeg = try EmulsionTestCase.sharedRenderer.export(SceneFixtures.flat(0.18, width: 64, height: 64), format: .jpeg)
        #expect(try Self.developer.rawDecoder(jpeg) == nil)
        #expect(Developer.asShotWhiteBalance(of: jpeg) == nil)
    }

    @Test func asShotWhiteBalanceIsReadWithoutDeveloping() throws {
        let data = Self.file(.linearRGB)
        let developed = try Self.developer.develop(data, whiteBalance: Self.tungsten)
        #expect(Developer.asShotWhiteBalance(of: data) == developed.asShotWhiteBalance)
    }
}
