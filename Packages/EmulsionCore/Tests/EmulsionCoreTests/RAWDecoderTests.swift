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

    static func developed(_ negative: Negative) -> RAWDevelopSupport.Developed {
        RAWDevelopSupport.Developed(chart: CameraWhiteBalanceTests.chart, negative)
    }

    @Test(arguments: SyntheticDNG.Mosaic.allCases)
    func asShotIsTheUntouchedFilesNeutral(mosaic: SyntheticDNG.Mosaic) throws {
        let data = Self.file(mosaic)
        let untouched = try #require(CIRAWFilter(imageData: data, identifierHint: Developer.dngTypeIdentifier))
        Developer.bypassAppleRendering(untouched)
        let reference = Self.developed(
            Negative(image: Developer.normalized(try #require(untouched.outputImage)), contract: .sceneReferred))
        let decoder = try #require(try Self.developer.rawDecoder(data, maxDimension: nil, anchor: .none))

        expectSameDevelop(Self.developed(try decoder.decode(whiteBalance: nil)), reference)
        let moved = Self.developed(try decoder.decode(whiteBalance: Self.tungsten))
        #expect(zip(moved.means, reference.means).contains { abs($0 - $1).max() > 0.1 }, "the white balance changes the develop")
        expectSameDevelop(Self.developed(try decoder.decode(whiteBalance: nil)), reference, "back at as shot:")
    }

    @Test(arguments: SyntheticDNG.Mosaic.allCases, [nil, 256] as [CGFloat?])
    func everyWhiteBalanceMatchesADevelopFromTheFile(mosaic: SyntheticDNG.Mosaic, maxDimension: CGFloat?) throws {
        let data = Self.file(mosaic)
        let decoder = try #require(try Self.developer.rawDecoder(data, maxDimension: maxDimension))
        for whiteBalance in Self.whiteBalances {
            let kept = try decoder.negative(whiteBalance: whiteBalance)
            let fresh = try Self.developer.develop(data, maxDimension: maxDimension, whiteBalance: whiteBalance)
            expectSameDevelop(Self.developed(kept), Self.developed(fresh), "white balance \(String(describing: whiteBalance)):")
            expectSameAnchor(kept.exposureAnchorStops, fresh.exposureAnchorStops)
            #expect(kept.asShotWhiteBalance == fresh.asShotWhiteBalance)
            #expect(kept.contract == .sceneReferred)
        }
    }

    @Test(arguments: SyntheticDNG.Mosaic.allCases)
    func aSlightlyWrongDevelopIsNotRounding(mosaic: SyntheticDNG.Mosaic) throws {
        let data = Self.file(mosaic)
        func pixels(kelvin: Double, stops: Double) throws -> [SIMD3<Double>] {
            let whiteBalance = CameraWhiteBalance(temperature: kelvin, tint: 25)
            return Fixtures.linear(try Self.developer.develop(data, whiteBalance: whiteBalance, exposureAnchorStops: stops).image)
        }
        let right = try pixels(kelvin: 4200, stops: 2)
        #expect(DevelopDifference(try pixels(kelvin: 4200, stops: 2), right).isRounding)
        #expect(!DevelopDifference(try pixels(kelvin: 4205, stops: 2), right).isRounding)
        #expect(!DevelopDifference(try pixels(kelvin: 4200, stops: 2.003), right).isRounding)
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
