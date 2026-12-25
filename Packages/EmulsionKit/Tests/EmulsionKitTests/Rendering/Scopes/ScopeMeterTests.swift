import CoreGraphics
import Foundation
import Testing

@testable import EmulsionKit

@Suite struct ScopeMeterTests {
    private let meter = ScopeMeter()

    private static func luma(_ code: ScopeChart.Code) -> Int {
        let luma = ScopeChart.luma(red: Double(code.red), green: Double(code.green), blue: Double(code.blue))
        return Int(luma.rounded())
    }

    /// The scope a plain loop over the chart's own codes gives.
    private static func counted(
        width: Int, height: Int, columns: Int, cell: (Int, Int) -> (column: Int, level: Int)
    ) -> ScopeDensity {
        var counts = [UInt32](repeating: 0, count: columns * ScopeDensity.levels)
        for y in 0..<height {
            for x in 0..<width {
                let cell = cell(x, y)
                counts[cell.column * ScopeDensity.levels + cell.level] += 1
            }
        }
        return ScopeDensity(columns: columns, counts: counts)
    }

    @Test func aGrayRampIsADiagonalOnTheWaveform() async throws {
        let ramp = try ScopeChart.image(width: 256, height: 4) { x, _ in (UInt8(x), UInt8(x), UInt8(x)) }
        let waveform = try #require(await meter.measure(ramp, as: .waveform).first)
        #expect(waveform == Self.counted(width: 256, height: 4, columns: 256) { x, _ in (x, x) })
    }

    @Test func colorBarsReadTheirLumaOnTheWaveform() async throws {
        let bars = try ScopeChart.image(width: 1024, height: 8) { x, _ in ScopeChart.bars[x / 128] }
        let waveform = try #require(await meter.measure(bars, as: .waveform).first)
        #expect(waveform == Self.counted(width: 1024, height: 8, columns: 256) { x, _ in (x / 4, Self.luma(ScopeChart.bars[x / 128])) })
    }

    @Test func theParadeSeparatesRedGreenAndBlue() async throws {
        let code = { (x: Int, y: Int) -> ScopeChart.Code in (UInt8(x % 256), UInt8((x * 3 + y) % 256), UInt8((x / 2 + y * 7) % 256)) }
        let chart = try ScopeChart.image(width: 512, height: 16, code)
        let parade = try await meter.measure(chart, as: .parade)
        let expected = [\ScopeChart.Code.red, \.green, \.blue].map { channel in
            Self.counted(width: 512, height: 16, columns: 256) { x, y in (x / 2, Int(code(x, y)[keyPath: channel])) }
        }
        #expect(parade == expected)
    }

    /// Cb and Cr of 75% bars from the BT.709-6 equations, worked by hand for red: Y' = 0.2126 × 191 = 40.6,
    /// Cb = −40.6 / 1.8556 + 128 = 106.1, Cr = (191 − 40.6) / 1.5748 + 128 = 223.5.
    @Test func colorBarsLandOnTheirVectorscopeTargets() async throws {
        let bars = try ScopeChart.image(width: 64, height: 8) { x, _ in ScopeChart.bars[x / 8] }
        let vectorscope = try #require(await meter.measure(bars, as: .vectorscope).first)
        let lit = vectorscope.counts.indices.filter { vectorscope.counts[$0] > 0 }.map {
            (cb: $0 / ScopeDensity.levels, cr: $0 % ScopeDensity.levels)
        }
        #expect(vectorscope[ScopeMeter.neutralChroma, ScopeMeter.neutralChroma] == 128, "white and black are neutral")
        #expect(lit.contains { $0.cb == 106 && ($0.cr == 223 || $0.cr == 224) }, "red")
        #expect(lit.count == 7)
        for bar in ScopeChart.bars {
            let target = ScopeMeter.chroma(red: Double(bar.red) / 255, green: Double(bar.green) / 255, blue: Double(bar.blue) / 255)
            #expect(lit.contains { abs(Double($0.cb) - target.cb) <= 0.51 && abs(Double($0.cr) - target.cr) <= 0.51 })
        }
    }

    @Test(arguments: [(1, 1), (3, 5), (255, 2), (257, 3), (641, 427)])
    func everyPixelIsCountedOnceAtAnySize(width: Int, height: Int) async throws {
        let chart = try ScopeChart.image(width: width, height: height) { x, y in (UInt8(x % 256), UInt8(y % 256), 77) }
        for kind in ScopeKind.allCases {
            for density in try await meter.measure(chart, as: kind) {
                #expect(density.counts.reduce(0) { $0 + Int($1) } == width * height, "\(kind)")
            }
        }
        let parade = try await meter.measure(chart, as: .parade)
        #expect(parade.allSatisfy { $0.columns == min(256, width) })
    }

    @Test func aDisplayP3FrameIsMeasuredInTheHistogramsCodes() async throws {
        let chart = try ScopeChart.image(width: 256, height: 8, space: CGColorSpace.displayP3) { x, y in
            (UInt8(x), UInt8(128 + y), UInt8(255 - x))
        }
        let histogram = try await RGBHistogram.measure(chart)
        for (density, channel) in zip(try await meter.measure(chart, as: .parade), histogram.channels) {
            let levels = (0..<ScopeDensity.levels).map { level in (0..<density.columns).reduce(0) { $0 + density[$1, level] } }
            // Two converters may round a code differently, so compare how far the running totals drift apart.
            let drift = zip(levels, channel).reduce(into: (sum: 0, total: 0)) { drift, pair in
                drift.sum += pair.0 - pair.1
                drift.total += abs(drift.sum)
            }
            #expect(Double(drift.total) / Double(256 * 8) < 0.6, "mean difference in codes")
        }
    }

    @Test func transparentNeutralsStayNeutral() async throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: 4, height: 1, bitsPerComponent: 8, bytesPerRow: 16, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.5)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 1))
        let image = try #require(context.makeImage())
        let vectorscope = try #require(await meter.measure(image, as: .vectorscope).first)
        #expect(vectorscope[ScopeMeter.neutralChroma, ScopeMeter.neutralChroma] == 4)
        let waveform = try #require(await meter.measure(image, as: .waveform).first)
        #expect(waveform[3, 0] == 1, "transparent reads as black")
    }

    @Test func aSupersededFrameIsStillMeasured() async throws {
        let chart = try ScopeChart.image(width: 4, height: 2) { _, _ in (10, 20, 30) }
        let meter = meter
        let densities = try await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await meter.measure(chart, as: .waveform)
        }.value
        #expect(densities[0].counts.reduce(0, +) == 8)
    }

    @Test func aTraceIsBrightestWhereMostPixelsAre() throws {
        var counts = [UInt32](repeating: 0, count: 2 * ScopeDensity.levels)
        counts[255] = 100
        counts[ScopeDensity.levels] = 25
        let trace = try #require(ScopeDensity(columns: 2, counts: counts).trace(tint: SIMD3(1, 0, 1), fullBrightness: 100))
        #expect(try ScopeChart.pixel(trace, x: 0, y: 0) == (255, 0, 255), "level 255 is the top row")
        #expect(try ScopeChart.pixel(trace, x: 1, y: 255) == (128, 0, 128), "a quarter of the pixels is half as bright")
        #expect(try ScopeChart.pixel(trace, x: 1, y: 0) == (0, 0, 0))
    }
}
