import CoreGraphics
import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// Real-file full-size renders checked tile by tile against an independent decode (MOV-147); can't run on CI
/// (docs/CONSTANTS.md). Each output must also repeat bit for bit.
@Suite(.enabled(if: RAWDevelopSupport.samplesFolders != nil), .serialized)
struct FullSizeRenderTests {
    static let repeats = 4
    /// Core Image's tiles are 256 px or larger; corrupted ones measured 15–134 codes off.
    static let tileSize = 256
    /// Measured worst clean tile 1.3 codes (mean |Δ| per channel) against the reference's other kernel path.
    static let tileTolerance = 3.0
    static let look: Adjustments = {
        var look = Adjustments()
        look.halation = 1
        look.seed = 7
        return look
    }()
    /// Tungsten 800 (MOV-148): the tungsten stock's 3200 K develop, the clipped-highlight estimate and scan toning.
    static let tungsten800: Adjustments = {
        var look = CuratedLooks.tungsten800
        look.seed = 7
        return look
    }()

    /// Tungsten 800 with a light leak (MOV-150): variation 74 is a loading band, 156 a deep loading fog.
    static func leaked(_ amount: Double, _ variation: Int) -> (String, Adjustments) {
        var look = tungsten800
        (look.lightLeak, look.lightLeakVariation) = (amount, variation)
        return ("tungsten800 leak \(amount) variation \(variation)", look)
    }

    @Test(arguments: [("halation", look), ("tungsten800", tungsten800), leaked(0.6, 74), leaked(1, 74), leaked(0.6, 156), leaked(1, 156)])
    func fullSizeRendersMatchAnIndependentDecode(_ lookName: String, _ look: Adjustments) throws {
        let urls = try RAWDevelopSupport.sampleURLs()
        try #require(!urls.isEmpty, "EMULSION_RAW_SAMPLES lists no .dng files")
        for url in urls {
            let name = "\(url.lastPathComponent) \(lookName)"
            let balance = look.developWhiteBalance
            let data = try Data(contentsOf: url)
            let renderer = try Renderer()
            let anchor = try #require(renderer.developer.rawDecoder(data, maxDimension: nil, anchor: .measured)).exposureAnchorStops
            let reference = try Self.pixels(
                renderer.cgImage(renderer.render(Self.referenceNegative(data, anchor: anchor, whiteBalance: balance), look)))
            // Another context decoding the same file first changed which renders corrupted.
            let other = try Renderer()
            _ = try other.export(
                other.render(other.developer.develop(data, whiteBalance: balance, exposureAnchorStops: anchor), look), format: .jpeg)
            var outputs: [String: Set<Data>] = [:]
            for run in 0..<Self.repeats {
                let developed = try renderer.developer.develop(data, whiteBalance: balance, exposureAnchorStops: anchor)
                outputs["export", default: []].insert(try renderer.export(renderer.render(developed, look), format: .jpeg))
                let rendered = try Self.pixels(renderer.cgImage(renderer.render(developed, look)))
                // A later graph that reads the develop with no caching at all: a lazy decode corrupts there.
                let uncached = try Self.pixels(Self.renderUncached(renderer.render(Self.uncachedRead(developed), look)))
                for (label, pixels) in [("render", rendered), ("uncached read", uncached)] {
                    let bad = Self.badTiles(pixels, reference)
                    let worst = Self.worstTile(pixels, reference)
                    print(
                        String(
                            format: "%@ %@ %d: worst tile %.2f codes at (%.0f, %.0f)", name, label, run, worst.codes, worst.at.x, worst.at.y
                        ))
                    #expect(bad.isEmpty, "\(name) \(label) \(run): \(bad.count) tiles off, first \(bad.first.map { "\($0)" } ?? "")")
                    outputs[label, default: []].insert(pixels.bytes)
                }
            }
            for (label, distinct) in outputs {
                #expect(distinct.count == 1, "\(name): \(label) differs between runs (\(distinct.count) versions)")
            }
        }
    }

    /// Apple's contrast-0 path (the develop's is `Developer.nearZeroContrast`), rendered alone into a buffer
    /// through a caching context, where it measured clean. `maxDimension` decodes a draft at that size, as a preview
    /// develop does (draft and full decodes differ by a few codes in places on real files).
    static func referenceNegative(
        _ data: Data, anchor: Double, whiteBalance: CameraWhiteBalance? = nil, maxDimension: CGFloat? = nil
    ) throws -> Negative {
        let raw = try RAWDevelopSupport.filter(data)
        Developer.bypassAppleRendering(raw)
        if raw.isContrastSupported { raw.contrastAmount = 0 }
        Developer.applyPreviewScale(raw, maxDimension: maxDimension, allowsDraftMode: true)
        return try RAWDecoder(raw, exposureAnchorStops: anchor, longestEdge: maxDimension, context: RAWDevelopSupport.rendererLikeContext)
            .negative(whiteBalance: whiteBalance)
    }

    /// The same develop (its clip level too, which the clipped-highlight estimate needs) read through an uncached
    /// intermediate.
    static func uncachedRead(_ negative: Negative) -> Negative {
        negative.with(image: negative.image.insertingIntermediate(cache: false), clippedHighlights: nil)
    }

    static let uncachedContext = CIContext(options: Renderer.contextOptions.merging([.cacheIntermediates: false]) { $1 })

    static func renderUncached(_ image: CIImage) throws -> CGImage {
        try #require(uncachedContext.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: Renderer.outputSpace))
    }

    struct Pixels {
        let width: Int
        let height: Int
        let rowBytes: Int
        let bytes: Data
    }

    static func pixels(_ image: CGImage) throws -> Pixels {
        let bytes = try #require(image.dataProvider?.data as Data?)
        return Pixels(width: image.width, height: image.height, rowBytes: image.bytesPerRow, bytes: bytes)
    }

    /// Origins of tiles whose mean |Δ| per colour channel is over `tileTolerance` codes.
    static func badTiles(_ a: Pixels, _ b: Pixels) -> [CGPoint] {
        guard a.width == b.width, a.height == b.height else { return [.zero] }
        let origins = stride(from: 0, to: a.height, by: tileSize).flatMap { y in
            stride(from: 0, to: a.width, by: tileSize).map { x in (x: x, y: y) }
        }
        return origins.filter { meanTileDifference(a, b, x: $0.x, y: $0.y) > tileTolerance }.map { CGPoint(x: $0.x, y: $0.y) }
    }

    /// The tile with the largest mean |Δ| per colour channel, and where it is.
    static func worstTile(_ a: Pixels, _ b: Pixels) -> (codes: Double, at: CGPoint) {
        guard a.width == b.width, a.height == b.height else { return (.infinity, .zero) }
        var worst = (codes: 0.0, at: CGPoint.zero)
        for y in stride(from: 0, to: a.height, by: tileSize) {
            for x in stride(from: 0, to: a.width, by: tileSize) {
                let codes = meanTileDifference(a, b, x: x, y: y)
                if codes > worst.codes { worst = (codes, CGPoint(x: x, y: y)) }
            }
        }
        return worst
    }

    private static func meanTileDifference(_ a: Pixels, _ b: Pixels, x tileX: Int, y tileY: Int) -> Double {
        var sum = 0
        var count = 0
        a.bytes.withUnsafeBytes { pa in
            b.bytes.withUnsafeBytes { pb in
                for y in tileY..<min(tileY + tileSize, a.height) {
                    for x in tileX..<min(tileX + tileSize, a.width) {
                        for channel in 0..<3 {
                            sum += abs(Int(pa[y * a.rowBytes + x * 4 + channel]) - Int(pb[y * b.rowBytes + x * 4 + channel]))
                        }
                        count += 3
                    }
                }
            }
        }
        return Double(sum) / Double(count)
    }
}

@Test func everyRenderCachesIntermediates() {
    #expect(Renderer.contextOptions[.cacheIntermediates] as? Bool == true)
}

@Test(arguments: RenderProcess.allCases) func viewfinderRendersOnlyCameraFrames(_ process: RenderProcess) throws {
    let renderer = EmulsionTestCase.sharedRenderer
    var look = Adjustments.neutral
    look.process = process
    let frame = SceneFixtures.flat(0.18, width: 16, height: 16)
    #expect(throws: Never.self) { try renderer.viewfinderImage(renderer.developer.viewfinderNegative(from: frame), look) }
    let dng = RAWDevelopChart.dng(.linearRGB, chart: RAWDevelopTests.chart, baselineStops: 0)
    let raw = try renderer.developer.develop(dng)
    #expect(throws: EmulsionError.renderFailed) { try renderer.viewfinderImage(raw, look) }
}

/// At contrast exactly 0 Apple's decode corrupts whole render tiles (MOV-147, docs/ENGINE.md).
@Test func developNeverSetsContrastToZero() throws {
    let raw = try RAWDevelopSupport.filter(RAWDevelopChart.dng(.bayerRGGB, chart: RAWDevelopTests.chart))
    try #require(raw.isContrastSupported, "the synthetic Bayer DNG no longer supports contrast; use a file that does")
    Developer.bypassAppleRendering(raw)
    #expect(raw.contrastAmount == Developer.nearZeroContrast)
    #expect(Developer.nearZeroContrast > 0)
}

/// Every RAW develop is one owned buffer, so no render can read Apple's lazy decode (MOV-147).
@Test(arguments: SyntheticDNG.Mosaic.allCases, [nil, 64] as [CGFloat?])
func everyRAWDevelopIsAnOwnedBuffer(_ mosaic: SyntheticDNG.Mosaic, maxDimension: CGFloat?) throws {
    let developer = EmulsionTestCase.sharedRenderer.developer
    let dng = RAWDevelopChart.dng(mosaic, chart: RAWDevelopTests.chart)
    func isHalfFloatBuffer(_ negative: Negative) -> Bool {
        negative.image.pixelBuffer.map(CVPixelBufferGetPixelFormatType) == kCVPixelFormatType_64RGBAHalf
    }
    #expect(isHalfFloatBuffer(try developer.develop(dng, maxDimension: maxDimension)))
    let decoder = try #require(developer.rawDecoder(dng, maxDimension: maxDimension))
    #expect(isHalfFloatBuffer(try decoder.negative()))
    #expect(isHalfFloatBuffer(try decoder.negative(whiteBalance: CameraWhiteBalance(temperature: 3200, tint: 0))))
}

/// The develop is Apple's decode rendered once into a half-float buffer: within half-float rounding of the decode read
/// through a context like the renderer's (Core Image's half-float working format already moves Bayer decodes more).
@Test(arguments: SyntheticDNG.Mosaic.allCases, [nil, CameraWhiteBalance(temperature: 3200, tint: 10)])
func developIsTheDecodeInHalfFloat(_ mosaic: SyntheticDNG.Mosaic, whiteBalance: CameraWhiteBalance?) throws {
    let dng = RAWDevelopChart.dng(mosaic, chart: RAWDevelopTests.chart, baselineStops: 1)
    let developed = try EmulsionTestCase.sharedRenderer.developer.develop(dng, whiteBalance: whiteBalance).image
    let decoded = try RAWDevelopSupport.decode(dng, whiteBalance: whiteBalance).image
    let worst = RAWDevelopSupport.worstRelativeDifference(
        RAWDevelopSupport.linearThroughRendererContext(developed), RAWDevelopSupport.linearThroughRendererContext(decoded),
        floor: RAWDevelopSupport.halfFloatFloor)
    #expect(worst < RAWDevelopSupport.halfFloatTolerance, "worst relative difference \(worst)")
}
