import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import simd

@testable import EmulsionMeasure

@Suite("Scan measurement: scale, patch selection and rim definitions (MOV-175)")
struct MeasurementRegressionTests {
    private struct Noise {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 33) / Double(1 << 31) - 0.5
        }
    }

    private static func noise(size: Int, amplitude: Double, seed: UInt64) -> [SIMD3<Double>] {
        var noise = Noise(state: seed)
        return (0..<size * size).map { _ in SIMD3(repeating: 128 + noise.next() * amplitude) }
    }

    private static func frame(_ size: Int, _ codes: [SIMD3<Double>]) -> MeasuredFrame {
        MeasuredFrame(name: "test", width: size, height: codes.count / size, codes: codes)
    }

    @Test("White grain at one pitch reads the same whatever each image's size", arguments: [1.0, 1.01, 1.2, 1.37, 2.0])
    func filterPassesTheSameGrainAtAnyRatio(ratio: Double) {
        // White noise of density S per film area has RMS √S / pitch, so amplitude grows with the pixel count.
        let base = 400
        let size = Int((Double(base) * ratio).rounded())
        let edges = [base, size]
        let settings = ScanGapReport.Settings(longEdges: edges)
        let rms = zip(edges, [24, 24 * Double(size) / Double(base)]).map { edge, amplitude in
            let frame = Self.frame(edge, Self.noise(size: edge, amplitude: amplitude, seed: 7))
            let values = frame.resampled(toLongEdge: settings.longEdgePixels).codes.map(\.x)
            let mean = values.reduce(0, +) / Double(values.count)
            return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)).squareRoot()
        }
        #expect(abs(rms[1] / rms[0] - 1) < 0.03, "\(rms)")
    }

    @Test("Resampling by a fractional ratio keeps a chromatic flat field")
    func resamplingKeepsColor() {
        let color = SIMD3<Double>(200, 90, 30)
        let small = Self.frame(300, Array(repeating: color, count: 60_000)).resampled(toLongEdge: 130)
        #expect(small.width == 130 && small.height == 87)
        #expect(small.codes.allSatisfy { simd_length($0 - color) < 1e-6 })
    }

    @Test("A frame with no flat patch reports no grain instead of its texture")
    func textureAloneIsNotGrain() {
        let size = 128
        let stripes = (0..<size * size).map { i in SIMD3<Double>(repeating: (i % size) % 32 < 16 ? 60 : 200) }
        let grain = GrainMetrics.measure(MeasuredFrame(name: "edges", width: size, height: size, codes: stripes))
        #expect(grain.flatTileCount == 0)
        #expect(grain.overallLumaRMSCodes == nil)

        let white = Array(repeating: SIMD3<Double>(repeating: 255), count: size * size)
        #expect(GrainMetrics.measure(MeasuredFrame(name: "clipped", width: size, height: size, codes: white)).flatTileCount == 0)
    }

    @Test("Evenly textured areas of the same brightness do not raise the grain reading")
    func grainComesFromTheQuietestPatches() throws {
        let size = 256
        var codes = Self.noise(size: size, amplitude: 24, seed: 11)
        let clean = try #require(
            GrainMetrics.measure(MeasuredFrame(name: "clean", width: size, height: size, codes: codes)).overallLumaRMSCodes)
        for y in 0..<size {
            for x in 0..<size where x < size * 5 / 8 {
                codes[y * size + x] += SIMD3(repeating: ((x / 4 + y / 4).isMultiple(of: 2) ? 25 : -25))
            }
        }
        let textured = try #require(
            GrainMetrics.measure(MeasuredFrame(name: "textured", width: size, height: size, codes: codes)).overallLumaRMSCodes)
        #expect(abs(textured / clean - 1) < 0.05, "\(textured) against \(clean)")
    }

    @Test("Lone textured areas at other brightnesses do not outvote the clean ones")
    func sparseTexturedBandsAreNotGrain() throws {
        // 8 clean tiles at 128, then one checkered tile each at 60, 80, 100, 170 and 190.
        let size = 64
        var codes = Self.noise(size: size * 4, amplitude: 24, seed: 5).prefix(size * size * 8).map { $0 }
        var tail = Noise(state: 9)
        for level in [60.0, 80, 100, 170, 190] {
            codes += (0..<size * size).map { i in
                let checker = (i % size / 4 + i / size / 4).isMultiple(of: 2) ? 25.0 : -25.0
                return SIMD3(repeating: level + checker + tail.next() * 24)
            }
        }
        // One tile wide, so each stretch of 4096 values is one tile.
        let grain = GrainMetrics.measure(Self.frame(size, codes))
        #expect(try abs(#require(grain.overallLumaRMSCodes) - 6.93) < 0.4)
    }

    @Test("Tiles whose grain is cut off by clipping in any channel are not measured")
    func clippedChannelsAreNotGrain() {
        var noise = Noise(state: 21)
        let warm = (0..<128 * 128).map { _ in
            SIMD3(min(255, 253 + noise.next() * 24), 120 + noise.next() * 24, 40 + noise.next() * 24)
        }
        #expect(GrainMetrics.measure(Self.frame(128, warm)).flatTileCount == 0)
    }

    @Test("Color grain on neutral shadows has neither saturation nor hue")
    func colorGrainIsNotColor() throws {
        var noise = Noise(state: 33)
        func shadows(_ level: Double) -> ToneColorMetrics {
            ToneColorMetrics.measure(
                Self.frame(
                    256, (0..<256 * 256).map { _ in SIMD3(noise.next(), noise.next(), noise.next()) * 12 + SIMD3(repeating: level) }))
        }
        let gray = shadows(40)
        #expect(gray.shadowHueDegrees == nil)
        #expect(try #require(gray.meanSaturation) < 0.05)
        #expect(shadows(6).meanSaturation ?? 0 < 0.2)
    }

    @Test("A cut-off image file is an error, not a measurement", arguments: [UTType.jpeg, .png], [300, 1500])
    func cutOffFileThrows(type: UTType, size: Int) throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "emulsion-cut-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        var noise = Noise(state: 2)
        let gray = (0..<size * size).map { _ in UInt8(128 + noise.next() * 40) }
        let provider = try #require(CGDataProvider(data: Data(gray) as CFData))
        let image = try #require(
            CGImage(
                width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        #expect(try MeasuredFrame(contentsOf: url).width == size)
        let whole = try Data(contentsOf: url)
        try whole.prefix(whole.count / 2).write(to: url)
        #expect(throws: MeasureError.unreadableImage(url.path)) { try MeasuredFrame(contentsOf: url) }
    }

    @Test("A few black pixels do not set the density grain of a shadow")
    func blackPixelsDoNotSetDensityGrain() throws {
        // Code 8 with 3 codes of grain; 0.8% of the pixels are black, under the clipping limit.
        var noise = Noise(state: 51)
        let codes = (0..<128 * 128).map { _ in SIMD3<Double>(repeating: 8 + noise.next() * 6) }
        let speckled = codes.enumerated().map { $0 % 125 == 0 ? SIMD3<Double>.zero : $1 }
        let clean = try #require(GrainMetrics.measure(Self.frame(128, codes)).overallDensityRMS)
        let black = try #require(GrainMetrics.measure(Self.frame(128, speckled)).overallDensityRMS)
        #expect(black < 1.5 * clean, "\(black) against \(clean)")
    }

    @Test("A grainy sky just under the clip is not a field of lamps")
    func grainySkyIsNotLamps() {
        var noise = Noise(state: 17)
        let sky = (0..<300 * 200).map { _ in SIMD3<Double>(repeating: min(255, 242 + noise.next() * 20)) }
        #expect(HalationMetrics.measure(Self.frame(300, sky)).detectedSourceCount == 0)
    }

    @Test("Grain around plain highlights is not a halo")
    func grainIsNotAHalo() {
        let (width, height) = (1440, 240)
        var noise = Noise(state: 29)
        let codes = (0..<width * height).map { i in
            let (x, y) = (i % width % 120 - 60, i / width % 120 - 60)
            if (0..<3).contains(x), (0..<2).contains(y) { return SIMD3<Double>(repeating: 255) }
            return SIMD3(60 + noise.next() * 45, 50 + noise.next() * 45, 40 + noise.next() * 45)
        }
        let metrics = HalationMetrics.measure(MeasuredFrame(name: "specks", width: width, height: height, codes: codes))
        #expect(metrics.measuredSourceCount == 24)
        #expect(metrics.haloedSourceCount <= 1, "\(metrics.haloedSourceCount)")
    }

    @Test("Warm ground between crowded lamps is not a halo")
    func crowdedLampsHaveNoBackground() {
        let (width, height) = (1440, 200)
        let codes = (0..<width * height).map { i in
            hypot(Double(i % width % 40 - 20), Double(i / width % 40 - 20)) <= 6 ? SIMD3<Double>(repeating: 255) : SIMD3(60, 40, 20)
        }
        let metrics = HalationMetrics.measure(MeasuredFrame(name: "bulbs", width: width, height: height, codes: codes))
        #expect(metrics.detectedSourceCount == 180)
        #expect(metrics.haloedSourceCount == 0)
    }

    /// Lamps of 8 px radius on a dark ground, each with red falling linearly to nothing 0.5 mm out.
    /// 36 mm over 1440 px, so one 0.025 mm profile bin is one pixel.
    private static func night(lamps: [(x: Int, y: Int, peak: Double)], grain: Double = 0) -> MeasuredFrame {
        let (width, height) = (1440, 200)
        var noise = Noise(state: 41)
        let codes = (0..<width * height).map { i in
            var color = SIMD3(20 + noise.next() * grain, 20 + noise.next() * grain, 20 + noise.next() * grain)
            for lamp in lamps {
                let edge = (hypot(Double(i % width - lamp.x), Double(i / width - lamp.y)) - 8) * 0.025
                if edge <= 0 { return SIMD3<Double>(repeating: 255) }
                if edge < 0.5 { color.x += lamp.peak * (1 - edge / 0.5) }
            }
            return color
        }
        return MeasuredFrame(name: "night", width: width, height: height, codes: codes)
    }

    @Test("Rim distances follow the film's definition, half of the peak and gone under 2%, with and without grain", arguments: [0.0, 24])
    func rimDistancesMatchTheFilmDefinition(grain: Double) throws {
        let lamps = (0..<6).map { (x: 120 + 240 * $0, y: 100, peak: 100.0) }
        let report = ScanGapReport.compare(reference: [Self.night(lamps: lamps, grain: grain)], render: [Self.night(lamps: lamps)])
        #expect(report.reference.totalHaloedSources == 6)
        #expect(try abs(#require(report.reference.medianHalationPeakCodes) - 97) < 5)
        #expect(try abs(#require(report.reference.halationHalfWidthMm) - 0.25) <= 0.0251)
        #expect(try abs(#require(report.reference.halationGoneMm) - 0.49) <= 0.0501)
        let hue = try #require(report.reference.meanRimHueDegrees)
        #expect(min(hue, 360 - hue) < 3, "\(hue)")
    }

    @Test("A bright sky's glow is not credited to a lamp near it")
    func skyGlowIsNotALampRim() {
        // A lamp without a halo in a dark gap (40 px radius) in a bright sky whose own glow reaches 14 px into the gap;
        // a dark corridor to the right gives the lamp a background.
        let (width, height) = (1440, 200)
        let codes = (0..<width * height).map { i in
            let (x, y) = (Double(i % width - 400), Double(i / width - 100))
            let r = hypot(x, y)
            if r <= 8 { return SIMD3<Double>(repeating: 255) }
            if x > 0, abs(y) < 12 { return SIMD3(20, 20, 20) }
            return r > 40 ? SIMD3(repeating: 255) : r > 26 ? SIMD3(80, 20, 20) : SIMD3(20, 20, 20)
        }
        let metrics = HalationMetrics.measure(MeasuredFrame(name: "gap", width: width, height: height, codes: codes))
        #expect(metrics.detectedSourceCount == 1)
        #expect(metrics.haloedSourceCount == 0)
    }

    @Test("The aggregate rim is the median over every lamp, not over images")
    func aggregateRimPoolsLamps() throws {
        let one = Self.night(lamps: [(400, 100, 100)])
        let three = Self.night(lamps: [(300, 100, 40), (700, 100, 40), (1100, 100, 40)])
        let report = ScanGapReport.compare(reference: [one, three], render: [three])
        let peak = try #require(report.reference.medianHalationPeakCodes)
        let expected = try #require(report.render.medianHalationPeakCodes)
        #expect(abs(peak - expected) < 1e-9, "\(peak) against \(expected)")
        #expect(report.reference.totalHaloedSources == 4)
    }

    @Test("Hue gaps wrap around red")
    func hueGapWraps() throws {
        func frame(_ color: SIMD3<Double>) -> MeasuredFrame {
            MeasuredFrame(name: "shadow", width: 64, height: 64, codes: Array(repeating: color, count: 4096))
        }
        // 350° and 10°.
        let report = ScanGapReport.compare(reference: [frame(SIMD3(60, 0, 10))], render: [frame(SIMD3(60, 10, 0))])
        let gap = try #require(report.gaps.first { $0.metric == "Shadow hue" })
        #expect(abs(try #require(gap.delta) - 20) < 1e-6)
    }

    @Test("The gap table covers every zone, band and hue, and leaves unseen ones empty")
    func gapTableIsComplete() {
        let gray = MeasuredFrame(name: "gray", width: 64, height: 64, codes: Array(repeating: SIMD3(128, 128, 128), count: 4096))
        let report = ScanGapReport.compare(reference: [gray], render: [gray])
        let rows = Dictionary(uniqueKeysWithValues: report.gaps.map { ($0.metric, $0) })
        for zone in ["shadows", "midtones", "highlights"] { #expect(rows["Grain density RMS, \(zone)"] != nil) }
        for metric in ["Haloed share of sources", "Halation rim hue", "Shadow hue", "Highlight hue", "Saturation, luma 205–256"] {
            #expect(rows[metric] != nil && rows[metric]?.reference == nil, "\(metric)")
        }
        #expect(rows["Saturation, luma 102–154"]?.reference == 0)
    }
}
