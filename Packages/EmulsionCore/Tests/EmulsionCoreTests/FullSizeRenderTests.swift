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
    /// Tiles are compared by `TileComparison`: corrupted ones measured 15–134 codes off, the worst clean tile 1.3 codes
    /// (mean |Δ| per channel) against the reference's other kernel path.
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

    /// Tungsten 800 with a light leak (MOV-150): the regression cases' band and deep fog
    /// (`LightLeakTests.theRegressionLeaksAreABandAndAFog`).
    static let band = RegressionCase.tungsten800Bands.lightLeakVariation
    static let fog = RegressionCase.tungsten800Fog.lightLeakVariation

    static func leaked(_ amount: Double, _ variation: Int) -> (String, Adjustments) {
        var look = tungsten800
        (look.lightLeak, look.lightLeakVariation) = (amount, variation)
        return ("tungsten800 leak \(amount) variation \(variation)", look)
    }

    @Test(arguments: [
        ("halation", look), ("tungsten800", tungsten800), leaked(0.6, band), leaked(1, band), leaked(0.6, fog), leaked(1, fog),
    ])
    func fullSizeRendersMatchAnIndependentDecode(_ lookName: String, _ look: Adjustments) throws {
        let urls = try RAWDevelopSupport.sampleURLs()
        try #require(!urls.isEmpty, "EMULSION_RAW_SAMPLES lists no .dng files")
        for url in urls {
            let name = "\(url.lastPathComponent) \(lookName)"
            let balance = look.developWhiteBalance
            let data = try Data(contentsOf: url)
            let renderer = try Renderer()
            let anchor = try #require(try renderer.developer.rawDecoder(data, maxDimension: nil, anchor: .measured)).exposureAnchorStops
            let reference = TileComparison.pixels(
                try renderer.cgImage(renderer.render(Self.referenceNegative(data, anchor: anchor, whiteBalance: balance), look)))
            // Another context decoding the same file first changed which renders corrupted.
            let other = try Renderer()
            _ = try other.export(
                other.render(other.developer.develop(data, whiteBalance: balance, exposureAnchorStops: anchor), look), format: .jpeg)
            var outputs: [String: Set<Data>] = [:]
            for run in 0..<Self.repeats {
                let developed = try renderer.developer.develop(data, whiteBalance: balance, exposureAnchorStops: anchor)
                outputs["export", default: []].insert(try renderer.export(renderer.render(developed, look), format: .jpeg))
                let rendered = TileComparison.pixels(try renderer.cgImage(renderer.render(developed, look)))
                // A later graph that reads the develop with no caching at all: a lazy decode corrupts there.
                let uncached = TileComparison.pixels(try Self.renderUncached(renderer.render(Self.uncachedRead(developed), look)))
                for (label, pixels) in [("render", rendered), ("uncached read", uncached)] {
                    let bad = TileComparison.badTiles(pixels, against: reference)
                    if let worst = TileComparison.tiles(pixels, against: reference)?.max(by: { $0.codes < $1.codes }) {
                        print(
                            String(format: "%@ %@ %d: worst tile %.2f codes at (%d, %d)", name, label, run, worst.codes, worst.x, worst.y))
                    }
                    #expect(bad.isEmpty, "\(name) \(label) \(run): \(bad.count) tiles off, first \(bad.first.map { "\($0)" } ?? "")")
                    outputs[label, default: []].insert(Data(pixels.bytes))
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

/// A full-size decode has a caching context of its own, freed with the decoder, so what it leaves allocated isn't there
/// while the look renders (MOV-228). Preview decoders share the renderer's.
@Test func aFullSizeDecodeFreesItsOwnContext() throws {
    let renderer = EmulsionTestCase.sharedRenderer
    let dng = RAWDevelopChart.dng(.bayerRGGB, chart: RAWDevelopTests.chart)
    #expect(try #require(try renderer.developer.rawDecoder(dng, maxDimension: 64)).context === renderer.context)
    weak var context: CIContext?
    let negative = try autoreleasepool {
        let decoder = try #require(try renderer.developer.rawDecoder(dng))
        #expect(decoder.context !== renderer.context)
        context = decoder.context
        return try decoder.negative()
    }
    #expect(context == nil)
    #expect(negative.image.pixelBuffer != nil)
    #expect(Renderer.fullSizeDecodeContextOptions[.cacheIntermediates] as? Bool == true)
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
    let decoder = try #require(try developer.rawDecoder(dng, maxDimension: maxDimension))
    #expect(isHalfFloatBuffer(try decoder.negative()))
    #expect(isHalfFloatBuffer(try decoder.negative(whiteBalance: CameraWhiteBalance(temperature: 3200, tint: 0))))
}

/// The develop is Apple's decode rendered once into a half-float buffer: within half-float rounding of the decode read
/// through a context like the renderer's (Core Image's half-float working format already moves Bayer decodes more).
@Test(arguments: SyntheticDNG.Mosaic.allCases, [nil, CameraWhiteBalance(temperature: 3200, tint: 10)])
func developIsTheDecodeInHalfFloat(_ mosaic: SyntheticDNG.Mosaic, whiteBalance: CameraWhiteBalance?) throws {
    let chart = RAWDevelopTests.chart
    let dng = RAWDevelopChart.dng(mosaic, chart: chart, baselineStops: 1)
    let developed = RAWDevelopSupport.linearThroughRendererContext(
        try EmulsionTestCase.sharedRenderer.developer.develop(dng, whiteBalance: whiteBalance).image)
    let decoded = RAWDevelopSupport.linearThroughRendererContext(
        try RAWDevelopSupport.decode(dng, whiteBalance: whiteBalance).image)
    let difference = DevelopDifference(developed, decoded)
    #expect(difference.worstPixel <= 1, "\(difference)")
    #expect(difference.worstMean <= RAWDevelopSupport.halfFloatStep, "\(difference)")
    expectSamePatches(
        chart.means(of: developed, width: chart.width, height: chart.height),
        chart.means(of: decoded, width: chart.width, height: chart.height))
}
