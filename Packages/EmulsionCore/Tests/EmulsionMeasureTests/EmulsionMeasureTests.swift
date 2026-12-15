import CoreGraphics
import EmulsionMeasure
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import simd

@Suite("Shared scan-measurement tool (MOV-175)")
struct EmulsionMeasureTests {
    private static func deterministicPRNG(_ seed: UInt64) -> () -> Double {
        var state = seed
        return {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double((state >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
        }
    }

    @Test("Grain metrics measure RMS, color share, detrended gradients, clipped-tile exclusion, and white vs clumped NPS")
    func grainMetricsWhiteVsClumpedAndDetrending() {
        let size = 128
        let next = Self.deterministicPRNG(42)
        // White monochrome noise around mid-gray (128 codes, ±12 uniform → RMS ≈ 6.93 codes).
        let whiteCodes: [SIMD3<Double>] = (0..<(size * size)).map { _ in
            let n = (next() - 0.5) * 24.0
            return SIMD3(repeating: min(255, max(0, 128 + n)))
        }
        let whiteFrame = MeasuredFrame(name: "white", width: size, height: size, codes: whiteCodes)
        let whiteGrain = GrainMetrics.measure(whiteFrame)

        #expect(whiteGrain.flatTileCount == 4)
        #expect(abs(whiteGrain.overallLumaRMSCodes - 6.93) < 0.8)
        #expect(whiteGrain.colorShare < 0.01, "monochrome grain has near-zero color share")
        #expect(whiteGrain.highToLowPower > 0.7 && whiteGrain.highToLowPower < 1.4, "white noise NPS is flat")
        let midZone = whiteGrain.zones.first { $0.zone == "midtones" }
        #expect(midZone?.tileCount == 4)

        // Smooth linear ramp (0.25 codes/px) with zero noise must detrend to ~0 RMS (not fake ~4.6-code grain).
        var rampCodes: [SIMD3<Double>] = []
        rampCodes.reserveCapacity(size * size)
        for y in 0..<size {
            for x in 0..<size {
                let v = 100.0 + 0.25 * Double(x) + 0.1 * Double(y)
                rampCodes.append(SIMD3(repeating: v))
            }
        }
        let rampGrain = GrainMetrics.measure(MeasuredFrame(name: "ramp", width: size, height: size, codes: rampCodes))
        #expect(rampGrain.overallLumaRMSCodes < 1e-6, "plane detrending removes smooth gradients")

        // Clipped pure-black tiles must be excluded so they don't drag grain RMS toward 0.
        var mixedCodes = whiteCodes
        for y in 0..<64 {
            for x in 0..<size { mixedCodes[y * size + x] = SIMD3(0, 0, 0) }
        }
        let mixedGrain = GrainMetrics.measure(MeasuredFrame(name: "mixed", width: size, height: size, codes: mixedCodes))
        #expect(mixedGrain.flatTileCount == 2, "two clipped black tiles excluded")
        #expect(abs(mixedGrain.overallLumaRMSCodes - 6.93) < 0.9)

        // Box-blurred (3×3) clumped grain with chromatic noise: lower high-to-low power, higher color share.
        let nextColor = Self.deterministicPRNG(99)
        let raw = (0..<(size * size)).map { _ in
            SIMD3(128 + (nextColor() - 0.5) * 30, 128 + (nextColor() - 0.5) * 30, 128 + (nextColor() - 0.5) * 30)
        }
        var blurred = raw
        for y in 1..<(size - 1) {
            for x in 1..<(size - 1) {
                var sum = SIMD3<Double>.zero
                for dy in -1...1 {
                    for dx in -1...1 { sum += raw[(y + dy) * size + (x + dx)] }
                }
                blurred[y * size + x] = sum / 9.0
            }
        }
        let clumpedFrame = MeasuredFrame(name: "clumped", width: size, height: size, codes: blurred)
        let clumpedGrain = GrainMetrics.measure(clumpedFrame)
        #expect(clumpedGrain.highToLowPower < whiteGrain.highToLowPower * 0.4, "blurred grain drops high-frequency power")
        #expect(clumpedGrain.colorShare > 0.5, "independent RGB channels yield high color share")

        // Smaller-than-tile frame returns flatTileCount == 0 and is excluded from aggregate grain medians.
        let tiny = MeasuredFrame(
            name: "tiny", width: 32, height: 32, codes: [SIMD3<Double>](repeating: SIMD3(128, 128, 128), count: 32 * 32))
        let tinyGrain = GrainMetrics.measure(tiny)
        #expect(tinyGrain.flatTileCount == 0)
        let agg = ScanGapReport.Aggregate.summarize([ScanGapReport.ImageReport.measure(tiny)])
        #expect(agg.medianLumaRMSCodes == nil)
    }

    @Test("Halation metrics detect haloed vs unhaloed lamps, isolate nearby sources, and exclude skies & noise spikes")
    func halationMetricsKnownRimAndExclusions() {
        // 360×240 frame on 36 mm long edge → 0.1 mm/pixel.
        let w = 360
        let h = 240
        let frameWidthMm = 36.0
        let mmPerPx = frameWidthMm / Double(w)
        let ground = SIMD3<Double>(20, 20, 20)
        var codes = [SIMD3<Double>](repeating: ground, count: w * h)

        // Lamp 1 at (100, 120), radius 3 px (0.3 mm), exponential red halo: peak 80 codes, half-width 0.30 mm.
        let lamp1 = (x: 100.0, y: 120.0, r: 3.0)
        // Lamp 2 at (260, 120), radius 3 px (0.3 mm), NO halo.
        let lamp2 = (x: 260.0, y: 120.0, r: 3.0)
        let halfWidthTargetMm = 0.30
        let decay = log(2.0) / halfWidthTargetMm

        for y in 0..<h {
            for x in 0..<w {
                let d1 = hypot(Double(x) - lamp1.x, Double(y) - lamp1.y)
                let d2 = hypot(Double(x) - lamp2.x, Double(y) - lamp2.y)
                if d1 <= lamp1.r || d2 <= lamp2.r {
                    codes[y * w + x] = SIMD3(255, 255, 255)
                } else {
                    let edgeMm = (d1 - lamp1.r) * mmPerPx
                    if edgeMm >= 0 && edgeMm < 1.2 {
                        let excess = 80.0 * exp(-decay * edgeMm)
                        codes[y * w + x] = SIMD3(min(255, ground.x + excess), ground.y, ground.z)
                    }
                }
            }
        }
        // Single-pixel noise spike (< 4 px) must be ignored.
        codes[10 * w + 10] = SIMD3(255, 255, 255)
        // Huge bright sky patch (> 5% of frame = > 4320 px) must be excluded.
        for y in 0..<25 {
            for x in 0..<w { codes[y * w + x] = SIMD3(255, 255, 255) }
        }

        let frame = MeasuredFrame(name: "lamps", width: w, height: h, frameWidthMillimetres: frameWidthMm, codes: codes)
        let metrics = HalationMetrics.measure(frame)

        #expect(metrics.detectedSourceCount == 2)
        #expect(metrics.haloedSourceCount == 1)
        #expect(metrics.unhaloedSourceCount == 1)
        let peak = metrics.medianPeakRedExcess ?? 0
        #expect(abs(peak - 70.0) < 20.0, "peak red excess = \(peak)")
        let halfW = metrics.medianHalfWidthMillimetres ?? 0
        #expect(abs(halfW - halfWidthTargetMm) < 0.12, "half-width = \(halfW) mm vs \(halfWidthTargetMm) mm")
        let gone = metrics.medianGoneMillimetres ?? 0
        #expect(gone > halfW && gone <= 1.2, "gone = \(gone) mm")
        #expect(metrics.meanRimHueDegrees != nil)
        #expect(metrics.medianPeakAtMillimetres != nil)

        // Zero-source frame returns nil rim stats.
        let dark = MeasuredFrame(name: "dark", width: 64, height: 64, codes: [SIMD3<Double>](repeating: ground, count: 64 * 64))
        let darkMetrics = HalationMetrics.measure(dark)
        #expect(darkMetrics.detectedSourceCount == 0)
        #expect(darkMetrics.medianPeakRedExcess == nil)
    }

    @Test("Tone and color metrics handle histograms, quantiles, circular wraparound, and opposing-hue cancellation")
    func toneColorMetricsKnownDistributionAndEdgeCases() {
        let w = 64
        let h = 64
        var codes: [SIMD3<Double>] = []
        codes.reserveCapacity(w * h)
        for y in 0..<h {
            for _ in 0..<w {
                if y < h / 2 {
                    // Cool blue shadows (hue 240°).
                    codes.append(SIMD3(20, 20, 60))
                } else {
                    // Warm yellow highlights (hue 60°).
                    codes.append(SIMD3(240, 240, 140))
                }
            }
        }
        let frame = MeasuredFrame(name: "split", width: w, height: h, codes: codes)
        let tone = ToneColorMetrics.measure(frame)

        #expect(abs(tone.red.histogram.reduce(0, +) - 1.0) < 1e-9)
        #expect(abs(tone.red.mean - 130.0) < 0.5)
        #expect(abs(tone.red.p05 - 20.0) < 0.5)
        #expect(abs(tone.red.p95 - 240.0) < 0.5)
        #expect(abs((tone.shadowHueDegrees ?? 0) - 240.0) < 1.0)
        #expect(abs((tone.highlightHueDegrees ?? 0) - 60.0) < 1.0)
        #expect(tone.saturationByBrightness.count == ToneColorMetrics.brightnessBands)
        #expect(tone.meanSaturation > 0.4)

        // Equal opposing hues (0° red and 180° cyan in shadows) cancel out → nil instead of bogus 0°.
        var opposing: [SIMD3<Double>] = []
        for i in 0..<(w * h) {
            opposing.append(i.isMultiple(of: 2) ? SIMD3(60, 20, 20) : SIMD3(20, 60, 60))
        }
        let oppTone = ToneColorMetrics.measure(MeasuredFrame(name: "opp", width: w, height: h, codes: opposing))
        #expect(oppTone.shadowHueDegrees == nil)
    }

    @Test("MeasuredFrame preserves EXIF orientation and unpremultiplies non-opaque alpha")
    func measuredFrameOrientationAndAlpha() throws {
        // 40×20 landscape image tagged `.right` (90° CW) must load upright as 20×40.
        let dir = FileManager.default.temporaryDirectory.appending(path: "emulsion-orient-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "rotated.jpg")
        try Self.writeSyntheticImage(to: url, width: 40, height: 20, r: 200, g: 100, b: 50, alpha: 255, orientation: .right, type: .jpeg)
        let loaded = try MeasuredFrame(contentsOf: url)
        #expect(loaded.width == 20 && loaded.height == 40)

        // Semi-transparent PNG (straight RGB 200, 100, 50 at alpha ~50%) must unpremultiply back near 200, 100, 50.
        let alphaURL = dir.appending(path: "alpha.png")
        try Self.writeSyntheticImage(to: alphaURL, width: 16, height: 16, r: 200, g: 100, b: 50, alpha: 128, orientation: .up, type: .png)
        let alphaFrame = try MeasuredFrame(contentsOf: alphaURL)
        let sample = alphaFrame.codes[0]
        #expect(abs(sample.x - 200) < 4 && abs(sample.y - 100) < 4 && abs(sample.z - 50) < 4)
    }

    @Test("emulsion-measure CLI produces deterministic JSON and Markdown gap reports and validates flags")
    func cliEndToEndAndErrorHandling() throws {
        let help = try MeasureTool.perform(try MeasureCommand(arguments: ["--help"]))
        #expect(help.contains("emulsion-measure"))
        #expect(throws: MeasureError.missingCommandLineOption("--reference")) {
            _ = try MeasureCommand(arguments: ["--render", "/tmp"])
        }
        #expect(throws: MeasureError.missingValue("--reference")) {
            _ = try MeasureCommand(arguments: ["--reference", "--render", "/tmp"])
        }
        #expect(throws: MeasureError.missingValue("--reference")) {
            _ = try MeasureCommand(arguments: ["--reference", "", "--render", "/tmp"])
        }
        #expect(throws: MeasureError.duplicateOption("--reference")) {
            _ = try MeasureCommand(arguments: ["--reference", "/tmp/a", "--reference", "/tmp/b", "--render", "/tmp/c"])
        }
        #expect(throws: MeasureError.unknownOption("--bogus")) {
            _ = try MeasureCommand(arguments: ["--bogus"])
        }
        #expect(throws: MeasureError.invalidNumber(option: "--frame-width-mm", text: "-5")) {
            _ = try MeasureCommand(arguments: ["--reference", "/tmp", "--render", "/tmp", "--frame-width-mm", "-5"])
        }
        #expect(MeasureTool.main(arguments: ["--bogus"]) == 64)
        #expect(MeasureTool.main(arguments: ["--reference", "/nonexistent-emulsion-dir", "--render", "/tmp"]) == 1)

        let root = FileManager.default.temporaryDirectory.appending(path: "emulsion-measure-\(UUID().uuidString)")
        let refDir = root.appending(path: "ref")
        let renDir = root.appending(path: "ren")
        let outDir = root.appending(path: "out")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: refDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: renDir, withIntermediateDirectories: true)

        try Self.writeSyntheticImage(
            to: refDir.appending(path: "scan01.png"), width: 64, height: 64, r: 120, g: 120, b: 120, alpha: 255, orientation: .up,
            type: .png)
        try Self.writeSyntheticImage(
            to: renDir.appending(path: "render01.png"), width: 64, height: 64, r: 140, g: 125, b: 115, alpha: 255, orientation: .up,
            type: .png)

        let cmd = try MeasureCommand(arguments: [
            "--reference", refDir.path, "--render", renDir.path, "--out", outDir.path, "--frame-width-mm", "36",
        ])
        let firstOutput = try MeasureTool.perform(cmd)
        let firstJSON = try Data(contentsOf: outDir.appending(path: "scan-gap-report.json"))
        let secondOutput = try MeasureTool.perform(cmd)
        let secondJSON = try Data(contentsOf: outDir.appending(path: "scan-gap-report.json"))

        #expect(firstOutput == secondOutput)
        #expect(firstJSON == secondJSON)
        let decoded = try JSONDecoder().decode(ScanGapReport.self, from: firstJSON)
        #expect(decoded.formatVersion == ScanGapReport.supportedFormatVersion)
        #expect(decoded.reference.imageCount == 1)
        #expect(decoded.render.imageCount == 1)
        #expect(decoded.gaps.count == 12)
    }

    private static func writeSyntheticImage(
        to url: URL, width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8, alpha: UInt8,
        orientation: CGImagePropertyOrientation, type: UTType
    ) throws {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let premulR = UInt8((Int(r) * Int(alpha) + 127) / 255)
        let premulG = UInt8((Int(g) * Int(alpha) + 127) / 255)
        let premulB = UInt8((Int(b) * Int(alpha) + 127) / 255)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            rgba[i] = premulR
            rgba[i + 1] = premulG
            rgba[i + 2] = premulB
            rgba[i + 3] = alpha
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let ctx = try #require(
            CGContext(
                data: &rgba, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        let cg = try #require(ctx.makeImage())
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        let props: [CFString: Any] = [kCGImagePropertyOrientation: orientation.rawValue]
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
    }
}
