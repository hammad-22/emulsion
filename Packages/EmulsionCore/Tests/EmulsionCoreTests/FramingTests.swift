import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Crop, straighten, turn and flip move the finished picture and change nothing in it (MOV-236).
struct FramingTests {
    private static let renderer = EmulsionTestCase.sharedRenderer

    /// Pixels in rows from the top.
    private struct Picture: Equatable {
        var rows: [[SIMD3<Double>]]

        init(rows: [[SIMD3<Double>]]) { self.rows = rows }

        init(_ image: CIImage) {
            let (codes, width) = (EmulsionTestCase.codes(image), Int(image.extent.width))
            rows = stride(from: codes.count - width, through: 0, by: -width).map { Array(codes[$0..<$0 + width]) }
        }

        var turnedClockwise: Picture { Picture(rows: rows[0].indices.map { x in rows.reversed().map { $0[x] } }) }
        var flipped: Picture { Picture(rows: rows.map { $0.reversed() }) }
        func cropped(x: Range<Int>, y: Range<Int>) -> Picture { Picture(rows: rows[y].map { Array($0[x]) }) }
        var shape: [Int] { [rows[0].count, rows.count] }

        /// The largest difference in any channel, in 8-bit codes; infinite for pictures of different shapes.
        func difference(_ other: Picture) -> Double {
            guard shape == other.shape else { return .infinity }
            let (mine, theirs) = (rows.flatMap { $0 }, other.rows.flatMap { $0 })
            return zip(mine, theirs).map { simd_abs($0 - $1).max() }.max() ?? 0
        }
    }

    /// A gradient with a lamp, no two corners alike.
    private static let scene = Negative(
        image: Fixtures.image(width: 240, height: 160, space: Renderer.workingSpace) { x, y in
            let isLamp = (150..<160).contains(x) && (40..<50).contains(y)
            return isLamp ? SIMD3(repeating: 8) : SIMD3(Float(x) / 240, Float(y) / 160, 0.2) * 0.6
        }, contract: .sceneReferred)

    /// Everything laid down on the frame: grain, halation, a light leak, local tone.
    private static func everything(_ process: RenderProcess, _ framing: Framing = Framing()) -> Adjustments {
        var a = Adjustments.defaults(for: process)
        (a.grain, a.halation, a.lightLeak, a.lightLeakVariation, a.shadows, a.seed) = (0.8, 0.8, 0.7, 12, 0.3, 77)
        a.framing = framing
        return a
    }

    private static func framing(
        flipped: Bool = false, turns: Int = 0, straighten: Double = 0, crop: Framing.Crop? = nil
    ) -> Framing {
        var framing = Framing()
        (framing.isFlipped, framing.quarterTurns, framing.straightenDegrees, framing.crop) = (flipped, turns, straighten, crop)
        return framing
    }

    @Test func aPhotoWithoutAFramingKeepsItsPicture() {
        #expect(Renderer.framed(Self.scene.image, Framing()) === Self.scene.image)
    }

    /// Grain, halation, the leak, the vignette and the noise are the whole frame's, in the same places.
    @Test(arguments: RenderProcess.allCases)
    func aCropIsACutOfTheFinishedPicture(process: RenderProcess) throws {
        let crop = Framing.Crop(centerX: 0.5, centerY: 0.25, width: 0.5, height: 0.5)
        // The digicam process keeps its own 4:3 frame until the photo has a crop, so the whole picture has one too.
        let whole = Picture(try Self.renderer.render(Self.scene, Self.everything(process, Self.framing(crop: .init()))))
        let cut = Picture(try Self.renderer.render(Self.scene, Self.everything(process, Self.framing(crop: crop))))
        #expect(whole.shape == [240, 160])
        #expect(cut.difference(whole.cropped(x: 60..<180, y: 0..<80)) < 0.01)
    }

    @Test(arguments: [false, true], 0..<4)
    func turnsAndFlipsMoveWholePixels(flipped: Bool, turns: Int) throws {
        var expected = Picture(try Self.renderer.render(Self.scene, Self.everything(.film)))
        if flipped { expected = expected.flipped }
        for _ in 0..<turns { expected = expected.turnedClockwise }
        let framed = Picture(try Self.renderer.render(Self.scene, Self.everything(.film, Self.framing(flipped: flipped, turns: turns))))
        #expect(framed.difference(expected) < 0.01)
    }

    /// Turning or flipping a framed photo turns or flips what is on screen, whatever its crop and angle.
    @Test(arguments: [(0.0, false), (0, true), (7, false), (7, true)], 0..<4)
    func turningAndFlippingKeepWhatTheCropShows(angle: (straighten: Double, flipped: Bool), turns: Int) {
        let (straighten, flipped) = angle
        let start = Self.framing(
            flipped: flipped, turns: turns, straighten: straighten,
            crop: .init(centerX: 0.4, centerY: 0.55, width: 0.4, height: 0.3))
        let picture = Picture(Renderer.framed(Self.scene.image, start))
        var (turned, mirrored) = (start, start)
        turned.turnClockwise()
        mirrored.flip()
        #expect(Picture(Renderer.framed(Self.scene.image, turned)).difference(picture.turnedClockwise) < 0.6)
        #expect(Picture(Renderer.framed(Self.scene.image, mirrored)).difference(picture.flipped) < 0.6)
    }

    /// Whatever the crop, a straightened photo shows only photo: a white one stays white and opaque to its corners.
    @Test(arguments: [-45.0, -12.5, -0.1, 0.1, 3, 30, 45], [(300.0, 200.0), (200, 300), (400, 100)])
    func straighteningNeverShowsAnEmptyCorner(degrees: Double, photo: (width: Double, height: Double)) throws {
        let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: photo.width, height: photo.height))
        let crops: [Framing.Crop?] = [
            nil, .init(), .init(centerX: 0, centerY: 1, width: 0.5, height: 0.2), .init(centerX: 0.9, width: 0.1, height: 1.4),
        ]
        for crop in crops {
            let framed = Renderer.framed(white, Self.framing(turns: 1, straighten: degrees, crop: crop))
            #expect(framed.extent.width >= 1 && framed.extent.height >= 1)
            let darkest = EmulsionTestCase.codes(framed).map { $0.min() }.min()
            #expect(try #require(darkest) > 254.9)
        }
    }

    /// Straightening without a crop keeps the photo's shape.
    @Test func straighteningAloneKeepsThePhotosShape() {
        let size = Self.framing(straighten: 10).placement(of: CGSize(width: 4032, height: 3024)).size
        #expect(abs(size.width / size.height - 4.0 / 3) < 0.001)
        #expect(size.width > 3200 && size.width < 4032)
    }

    /// Positive straightens clockwise: what is right of the crop's center moves down. The center stays.
    @Test func straighteningTurnsClockwiseAroundTheCrop() {
        let crop = Framing.Crop(centerX: 0.25, centerY: 0.5, width: 0.3, height: 0.3)
        let placement = Self.framing(straighten: 20, crop: crop).placement(of: CGSize(width: 400, height: 400))
        let center = CGPoint(x: 100, y: 200).applying(placement.transform)
        let right = CGPoint(x: 120, y: 200).applying(placement.transform)
        #expect(abs(center.x - placement.size.width / 2) < 0.01 && abs(center.y - placement.size.height / 2) < 0.01)
        #expect(right.y < center.y - 5 && right.x > center.x)
    }

    /// The original in Compare is framed as the render beside it.
    @Test(arguments: [0.0, -6])
    func theOriginalIsFramedAsTheRender(straighten: Double) throws {
        let framing = Self.framing(
            flipped: true, turns: 3, straighten: straighten, crop: .init(centerX: 0.45, centerY: 0.6, width: 0.5, height: 0.4))
        let picture = Fixtures.image(width: 240, height: 160, space: Renderer.outputSpace) { x, y in
            SIMD3(Float(x) / 240, Float(y) / 160, 0.3)
        }
        let original = try #require(framing.applied(to: Self.renderer.cgImage(picture)))
        let framed = Picture(Renderer.framed(picture, framing))
        #expect(Picture(CIImage(cgImage: original)).difference(framed) < 1.5)
    }

    /// Straightening turns the photo's own grain without washing it out: Core Image runs the grain kernel at the turned
    /// positions, where turning finished pixels would lose 16% of its strength.
    @Test(arguments: [0.5, 5, 30])
    func straighteningKeepsTheGrain(degrees: Double) throws {
        var a = Adjustments.neutral
        (a.grain, a.seed) = (0.35, 9)
        let flat = Negative(image: SceneFixtures.flat(0.18, width: 4032, height: 3024), contract: .sceneReferred)
        func luma(_ image: CIImage) -> [Double] { EmulsionTestCase.codes(image).map(EmulsionTestCase.luma) }
        let whole = try Self.renderer.materialized(Self.renderer.render(flat, a))
        a.framing = Self.framing(crop: .init(width: 0.15, height: 0.15))
        let level = EmulsionTestCase.sd(luma(try Self.renderer.render(flat, a)))
        a.framing.straightenDegrees = degrees
        let straightened = luma(try Self.renderer.render(flat, a))
        #expect(abs(EmulsionTestCase.sd(straightened) / level - 1) < 0.05)
        #expect(GrainMeasurement.correlation(straightened, luma(Renderer.framed(whole, a.framing))) > 0.9)
    }

    /// A preview shows the same part of the photo as the full-size export, which shrinks to it.
    @Test(arguments: [0.0, 5])
    func aPreviewShowsTheExportsCrop(straighten: Double) throws {
        var a = Adjustments.neutral
        a.framing = Self.framing(turns: 1, straighten: straighten, crop: .init(centerX: 0.4, centerY: 0.5, width: 0.5, height: 0.4))
        let gradient = Fixtures.image(width: 1600, height: 1200, space: Renderer.workingSpace) { x, y in
            SIMD3(Float(x) / 1600, Float(y) / 1200, 0.2) * 0.6
        }
        let full = Negative(image: gradient, contract: .sceneReferred)
        let export = try Self.renderer.render(full, a, intent: .export)
        let preview = try Self.renderer.render(Self.renderer.resized(full, longestEdge: 800), a)
        #expect(export.extent.size == CGSize(width: 600, height: 640))
        #expect(preview.extent.size == CGSize(width: 300, height: 320))
        let shrunk = Picture(export.clampedToExtent().lanczosScaled(by: 0.5).cropped(to: preview.extent))
        #expect(Picture(preview).difference(shrunk) < 1)
    }

    /// The negative file a lab gets is the framed photo, as its print is.
    @Test func theExportedNegativeIsFramed() throws {
        var a = Self.everything(.film)
        let whole = try DPXImage(Self.renderer.negativeDPX(Self.scene, a))
        a.framing = Self.framing(turns: 1, crop: .init(width: 0.5, height: 0.25))
        let framed = try DPXImage(Self.renderer.negativeDPX(Self.scene, a))
        #expect(whole.header.width == 240 && whole.header.height == 160)
        #expect(framed.header.width == 80 && framed.header.height == 60)
    }

    @Test func damagedValuesAreBroughtIntoRange() {
        var framing = Self.framing(turns: -1, straighten: 400, crop: .init(centerX: 9, centerY: -3, width: 0, height: 80))
        framing = framing.clamped()
        #expect(framing.quarterTurns == 3 && framing.straightenDegrees == 45)
        #expect(framing.crop == .init(centerX: 1, centerY: 0, width: 0.02, height: 2.0.squareRoot()))
    }

    @Test func turningAndFlippingADamagedFramingRepairsIt() {
        var turned = Self.framing(turns: .max)
        turned.turnClockwise()
        var flipped = Self.framing(turns: .min)
        flipped.flip()
        #expect(turned.quarterTurns == 0 && flipped.quarterTurns == 0)
    }

    /// Moving a crop never changes its size, and a square one stays square.
    @Test func aCropKeepsItsSizeWhereverItIs() {
        for step in 0..<200 {
            let center = Double(step) / 199
            let framing = Self.framing(crop: .init(centerX: center, centerY: 1 - center, width: 0.3, height: 0.4))
            #expect(framing.placement(of: CGSize(width: 4032, height: 3024)).size == CGSize(width: 1210, height: 1210))
        }
    }

    /// What the crop screen opens on is what the photo showed before it.
    @Test(arguments: RenderProcess.allCases, [(240.0, 160.0), (160, 240), (200, 200)])
    func theUncroppedFrameIsWhatRendersWithoutACrop(process: RenderProcess, photo: (Double, Double)) throws {
        let size = CGSize(width: photo.0, height: photo.1)
        let frame = process.uncroppedFrame(of: size)
        let shown =
            process == .digicam
            ? Renderer.sensorFrame(CIImage.black.cropped(to: CGRect(origin: .zero, size: size)), keepsWholePhoto: false).extent.size : size
        #expect(Self.framing(crop: frame).placement(of: size).size == shown)
    }

    @Test(arguments: [0.0, -6, 30], 0..<4)
    func theShownCropIsTheOneThatRenders(straighten: Double, turns: Int) {
        let photo = CGSize(width: 300, height: 200)
        let framing = Self.framing(
            turns: turns, straighten: straighten, crop: Framing.Crop(centerX: 0.9, centerY: 0.2, width: 0.8, height: 0.5))
        let shown = framing.shownCrop(of: photo)
        let (turned, rendered) = (framing.turnedSize(of: photo), framing.placement(of: photo).size)
        #expect(abs(shown.width * turned.width - rendered.width) <= 1)
        #expect(abs(shown.height * turned.height - rendered.height) <= 1)
        var again = framing
        again.crop = shown
        #expect(abs(again.shownCrop(of: photo).width - shown.width) < 1e-9, "a shown crop already fits")
    }

    @Test func aRecipeNeverCarriesAFraming() throws {
        let cropped = Self.everything(.film, Self.framing(turns: 1, crop: .init(width: 0.5)))
        let recipe = try Recipe(name: "Cropped", adjustments: cropped)
        #expect(recipe.adjustments.framing == Framing())
        #expect(try !String(decoding: recipe.encoded(), as: UTF8.self).contains("framing"))
        #expect(recipe.applying(to: Adjustments()).framing == Framing())
        #expect(recipe.applying(to: cropped) == cropped && recipe.matches(cropped))
    }
}
