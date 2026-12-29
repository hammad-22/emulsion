import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// A preview shows the grain of the full-size export shrunk to its size (`Kernels.printGrainPreview`, MOV-230).
struct PreviewGrainTests {
    private static let renderer = EmulsionTestCase.sharedRenderer

    /// The grain of a mid-gray strip in display codes.
    private struct Grain {
        let luma: [Double]
        let sigma: Double
        private let width: Int
        private let redMinusGreen: [Double]

        init(_ image: CIImage) {
            let codes = EmulsionTestCase.codes(image)
            luma = codes.map(EmulsionTestCase.luma)
            sigma = EmulsionTestCase.sd(luma)
            redMinusGreen = codes.map { $0.x - $0.y }
            width = Int(image.extent.width)
        }

        /// The color hint.
        var colorSigma: Double { EmulsionTestCase.sd(redMinusGreen) }

        /// Fine over coarse noise power.
        var highToLowPower: Double {
            GrainStatistics.Patch(densities: luma, width: width, height: luma.count / width).highToLowPower
        }

        /// How much the strength varies from one 32 px tile to the next, relative to their mean.
        var unevenness: Double {
            let side = 32
            var tiles: [Double] = []
            for y in stride(from: 0, through: luma.count / width - side, by: side) {
                for x in stride(from: 0, through: width - side, by: side) {
                    var tile: [Double] = []
                    for row in y..<(y + side) {
                        let start = row * width + x
                        tile += luma[start..<(start + side)]
                    }
                    tiles.append(EmulsionTestCase.sd(tile))
                }
            }
            return EmulsionTestCase.sd(tiles) / EmulsionTestCase.mean(tiles)
        }
    }

    private static func strip(longEdge: Double) -> Negative {
        Negative(image: SceneFixtures.flat(0.18, width: Int(longEdge), height: Int(longEdge / 4)), contract: .sceneReferred)
    }

    private static func grained(_ amount: Double) -> Adjustments {
        var a = Adjustments.neutral
        (a.grain, a.seed) = (amount, 9)
        return a
    }

    private static func compare(preview: Double, photo: Double, amount: Double) throws -> (preview: Grain, export: Grain) {
        let full = strip(longEdge: photo)
        let small = renderer.resized(full, longestEdge: preview)
        let export = try renderer.render(full, grained(amount), intent: .export)
        let shrunk = export.lanczosScaled(by: preview / photo).cropped(to: small.image.extent)
        return (Grain(try renderer.render(small, grained(amount))), Grain(shrunk))
    }

    /// The sizes of MOV-230, from phone photos of 12 and 48 MP, and the app's own preview sizes. Strength within 10%
    /// (measured 0.94–1.07; before, 0.72 at 1179 px, 0.80 at 1600 and 1.15 at 2556), color grain within 12%, fine
    /// against coarse detail within 30%, and the same specks in the same places (correlation above 0.8, measured 0.84–0.95; before, below 0.1
    /// up to 2048 px).
    @Test(arguments: [1179.0, 1280, 1600, 2048, 2556, 2560], [(4032.0, 0.35), (8064, 0.35), (4032, 1)])
    func previewShowsTheExportsGrain(preview: Double, photo: (longEdge: Double, amount: Double)) throws {
        let grain = try Self.compare(preview: preview, photo: photo.longEdge, amount: photo.amount)
        let strength = grain.preview.sigma / grain.export.sigma
        let color = grain.preview.colorSigma / grain.export.colorSigma
        let detail = grain.preview.highToLowPower / grain.export.highToLowPower
        let match = GrainMeasurement.correlation(grain.preview.luma, grain.export.luma)
        print(
            String(
                format: "PREVIEW GRAIN %.0f of %.0f px, amount %.2f: strength %.3f, color %.3f, detail %.2f, correlation %.3f", preview,
                photo.longEdge, photo.amount, strength, color, detail, match))
        #expect(abs(strength - 1) < 0.1)
        #expect(abs(color - 1) < 0.12)
        #expect(abs(detail - 1) < 0.3)
        #expect(match > 0.8)
    }

    /// Thumbnails, photos no larger than the bundled samples (whose exports have sub-pixel cells) and previews close to
    /// their photo's size, where a few whole pixels stand in for the shrink's weights: strength within 15%.
    @Test(
        arguments: [(512.0, 4032.0), (512, 1800), (1280, 1800), (1536, 1800), (1792, 1800), (1792, 2400), (2048, 2400), (2560, 3024)],
        [0.35, 1])
    func smallPhotosAndThumbnailsStayClose(size: (preview: Double, photo: Double), amount: Double) throws {
        let grain = try Self.compare(preview: size.preview, photo: size.photo, amount: amount)
        let strength = grain.preview.sigma / grain.export.sigma
        let match = GrainMeasurement.correlation(grain.preview.luma, grain.export.luma)
        print(
            String(
                format: "PREVIEW GRAIN %.0f of %.0f px, amount %.2f: strength %.3f, correlation %.3f", size.preview, size.photo, amount,
                strength, match))
        #expect(abs(strength - 1) < 0.15)
        #expect(match > 0.75)
    }

    /// Near simple ratios (1, 1.5, 2) an unshifted grid beats against the photo's pixels: patches of sharp and soft grain, up
    /// to 3 times as uneven as the export's.
    @Test(arguments: [(1792.0, 1800.0), (2560, 2592), (1792, 2592), (2048, 3080), (1792, 2700), (896, 1800), (1280, 2700), (2560, 4032)])
    func grainIsAsEvenAsTheExports(size: (preview: Double, photo: Double)) throws {
        let grain = try Self.compare(preview: size.preview, photo: size.photo, amount: 0.35)
        let (preview, export) = (grain.preview.unevenness, grain.export.unevenness)
        print(String(format: "PREVIEW GRAIN unevenness, %.0f of %.0f px: %.3f, export %.3f", size.preview, size.photo, preview, export))
        #expect(preview < 1.25 * export)
    }

    /// A photo that isn't shrunk previews with the export's own grain, bit for bit.
    @Test(arguments: [1800.0, 2400])
    func aPhotoThatFitsIsItsExport(longEdge: Double) throws {
        let full = Self.strip(longEdge: longEdge)
        let preview = try Self.renderer.render(Self.renderer.resized(full, longestEdge: 2560), Self.grained(0.35))
        let export = try Self.renderer.render(full, Self.grained(0.35), intent: .export)
        #expect(Fixtures.linear(preview) == Fixtures.linear(export))
    }

    /// Every way to a smaller develop records the photo's size, and a full-size one doesn't.
    @Test func smallerDevelopsKnowTheirPhotosSize() throws {
        let developer = Self.renderer.developer
        let raw = RAWDevelopChart.dng(.bayerRGGB, chart: RAWDevelopChart.chart())
        for data in [raw, try ExportTests.cameraJPEG()] {
            let full = try developer.develop(data)
            #expect(full.photoLongEdge == nil)
            let size = max(full.size.width, full.size.height)
            #expect(try developer.develop(data, maxDimension: size).photoLongEdge == nil)
            let small = try developer.develop(data, maxDimension: size / 2)
            #expect(small.photoLongEdge == size)
            let smaller = try Self.renderer.preview(small, longestEdge: size / 4)
            #expect(smaller.photoLongEdge == size)
            #expect(smaller.withHighlightEnergy(nil).photoLongEdge == size)
        }
    }

    @Test func aViewfinderFrameHasTheCapturesSize() {
        let frame = Self.renderer.developer.viewfinderNegative(from: SceneFixtures.flat(0.18, width: 1280, height: 320))
        #expect(frame.photoLongEdge == Developer.captureLongEdge)
    }

    /// So the viewfinder can assume a 12 MP capture.
    @Test func a48MPCaptureShowsNearlyTheSameGrain() throws {
        var preview = Negative(image: SceneFixtures.flat(0.18, width: 1280, height: 320), contract: .sceneReferred, photoLongEdge: 4032)
        let small = Grain(try Self.renderer.render(preview, Self.grained(0.35))).sigma
        preview.photoLongEdge = 8064
        #expect(abs(Grain(try Self.renderer.render(preview, Self.grained(0.35))).sigma / small - 1) < 0.05)
    }
}
