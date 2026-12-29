import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The looks' grain (`Kernels.printGrain`, artistic, docs/DECISIONS.md, 15 Nov 2026).
struct PrintGrainTests {
    private static let (width, height) = (1200, 900)

    /// Display luma of a flat neutral patch `stops` from mid-gray with grain `amount` and `seed`, centre 400 × 400.
    private static func luma(stops: Double, amount: Double, seed: Double) throws -> [Double] {
        var a = Adjustments.neutral
        (a.grain, a.seed) = (amount, seed)
        let image = try EmulsionTestCase.render(GrainMeasurement.flat(stops: stops, width: width, height: height), a)
        return GrainMeasurement.lumaCodes(GrainMeasurement.linearCrop(image, x: 400, y: 250, size: 400))
    }

    /// `luma` with grain off, shared by the tests that measure the grain field alone.
    private static let cleanLuma = Result { try luma(stops: 0, amount: 0, seed: 0) }

    @Test func grainZeroIsTheCleanRender() throws {
        let clean = try EmulsionTestCase.render(GrainMeasurement.flat(stops: 0, width: Self.width, height: Self.height), .neutral)
        var a = Adjustments.neutral
        a.seed = 9
        let zero = try EmulsionTestCase.render(GrainMeasurement.flat(stops: 0, width: Self.width, height: Self.height), a)
        #expect(EmulsionTestCase.codes(zero) == EmulsionTestCase.codes(clean))
    }

    @Test func sameSeedSameGrain() throws {
        #expect(try Self.luma(stops: 0, amount: 0.35, seed: 12) == Self.luma(stops: 0, amount: 0.35, seed: 12))
    }

    /// Seeds below 4096 (every seed saved before 23-bit seeds was below 1024) give exactly the offset of the hash before
    /// the seed split, fract((seed + shift)·k), so their grain pattern didn't move with the split (SeededHash.h).
    @Test(arguments: [0.0, 1, 72, 1023, 4095])
    func seedsBelow4096KeepTheirHashOffset(seed: Double) {
        let k = SIMD3<Float>(0.6180339887, 0.7548776662, 0.5698402910)
        for shift: Float in [0, 1.7, 2.9, 5.3] {
            let product = (Float(seed) + shift) * k
            let before = product - product.rounded(.down)
            #expect(PrintGrainReference.seedOffset(Float(seed), shift) == before, "seed \(seed), shift \(shift)")
        }
    }

    /// Photo seeds run to 2^23; neighbouring seeds must give independent grain (the float hash used to lose the
    /// fraction of seed·k there).
    @Test(arguments: [(3.0, 4.0), (4_000_000.0, 4_000_001.0), (8_388_606.0, 8_388_607.0)])
    func neighbouringSeedsGiveIndependentGrain(seeds: (Double, Double)) throws {
        let clean = try Self.cleanLuma.get()
        let a = zip(try Self.luma(stops: 0, amount: 0.35, seed: seeds.0), clean).map { $0 - $1 }
        let b = zip(try Self.luma(stops: 0, amount: 0.35, seed: seeds.1), clean).map { $0 - $1 }
        let r = GrainMeasurement.correlation(a, b)
        #expect(abs(r) < 0.05, "seeds \(seeds): r \(r)")
    }

    /// A lab tuning (MOV-179) with every grain argument off its approved value, for the lab kernel `printGrainLab`.
    static let labTuning: PrintGrainTuning = {
        var t = PrintGrainTuning()
        (t.cellScale, t.coarseWeight, t.toneBalance, t.speckSpread, t.colorHint, t.seedOffset) = (1.4, 1.1, 0.5, 0.4, 0.3, 3)
        (t.fineOctaveWeight, t.coarseScale, t.coarseKnee, t.speckBase) = (0.8, 2.6, 0.7, 0.3)
        (t.strength, t.toneShadowRise, t.toneHighlightFall) = (0.07, 0.4, 0.9)
        return t
    }()

    /// The approved grain, the all-moved lab tuning and each grain argument moved alone (`LabTuningTests.GrainMove`).
    static let cpuCopyTunings: [PrintGrainTuning] =
        [PrintGrainTuning(), labTuning]
        + LabTuningTests.GrainMove.allCases.map { move in
            var t = PrintGrainTuning()
            move.apply(to: &t)
            return t
        }

    /// The lab kernel's worst relative error against the CPU copy, looser than the approved kernel's own: measured worst
    /// 1.2e-2 (knee 1 at amount 1, the strongest grain, where the float hash rounds differently), p99 ≤ 7.9e-4.
    static let labKernelTolerance: Float = 3e-2

    /// The kernel equals its CPU copy (`PrintGrainReference`) on random colors, below and above the coarse octave's knee.
    /// Approved: measured relative error median 4e-6, p99 2.2e-4, worst 2.7e-3 (a few pixels where the float hash rounds
    /// differently). Lab tunings run `printGrainLab`, held to `labKernelTolerance`.
    @Test(arguments: [0.35, 1.0], cpuCopyTunings)
    func kernelMatchesItsCPUCopy(amount: Double, tuning: PrintGrainTuning) throws {
        let errors = try compareWithCPUCopy(amount: amount, tuning: tuning).errors
        #expect(errors[errors.count * 99 / 100] < 1e-3)
        #expect(try #require(errors.last) < (tuning == .approved ? 1e-2 : Double(Self.labKernelTolerance)))
    }

    /// `printGrainPreview` equals its CPU copy, with grain cells wider than a pixel of the photo and with cells that aren't.
    /// The photo is tiny, with cells scaled up to match: thousands of pixels in, the float hash rounds differently on the
    /// GPU and the CPU, in `printGrain` too. It still does at a few pixels here, and this grain is strong, so the grain is
    /// compared as a whole (measured correlation at least 0.994, median error 3.3e-4).
    @Test(arguments: [2.0, 4], [10.0, 30])
    func previewKernelMatchesItsCPUCopy(reduction: Double, cellScale: Double) throws {
        for var tuning in [PrintGrainTuning(), Self.labTuning] {
            tuning.cellScale = cellScale
            let (errors, correlation) = try compareWithCPUCopy(amount: 1, tuning: tuning, reduction: reduction)
            #expect(errors[errors.count / 2] < 1e-3)
            #expect(correlation > 0.99)
        }
    }

    /// Each pixel's error relative to the pixel, as the grain multiplies it, in rising order; and how the two grains correlate.
    private func compareWithCPUCopy(
        amount: Double, tuning: PrintGrainTuning, reduction: Double = 1
    ) throws -> (errors: [Double], correlation: Double) {
        let (width, height, seed) = (48, 24, 4_000_123.0)
        var rng = SplitMix64(seed: 11)
        let colors = (0..<(width * height)).map { _ in
            SIMD3<Float>(
                Float.random(in: 0.002...1, using: &rng), Float.random(in: 0.002...1, using: &rng), Float.random(in: 0.002...1, using: &rng)
            )
        }
        let image = Fixtures.image(width: width, height: height, space: Fixtures.linearSRGB) { x, y in colors[y * width + x] }
            .transformed(by: CGAffineTransform(translationX: 10, y: 5))
        let longEdge = Double(width)
        let gpu = Fixtures.linear(
            try EmulsionTestCase.kernels.printGrain(
                image, photoLongEdge: reduction * longEdge, amount: amount, seed: seed, tuning: tuning))
        let params = Kernels.printGrainParameters(
            longEdge: reduction * longEdge, amount: amount, seed: seed, cellScale: tuning.cellScale)
        let samples = reduction > 1 ? Kernels.previewGrainSamples(cell: params.y / reduction) : 1
        var (errors, gpuGrain, cpuGrain): ([Double], [Double], [Double]) = ([], [], [])
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let cpu = SIMD3<Double>(
                    PrintGrainReference.grain(
                        colors[i], x: x + 10, y: y + 5, amount: Float(amount), seed: Float(seed), longEdge: longEdge,
                        tuning: tuning, reduction: Float(reduction), samples: samples))
                let pixel = simd_max(SIMD3<Double>(colors[i]), SIMD3(repeating: 1e-3))
                errors.append(simd_reduce_max(simd_abs(cpu - gpu[i]) / pixel))
                gpuGrain.append(gpu[i].y / pixel.y)
                cpuGrain.append(cpu.y / pixel.y)
            }
        }
        errors.sort()
        let (median, p99, worst) = (errors[errors.count / 2], errors[errors.count * 99 / 100], errors.last ?? 0)
        let correlation = GrainMeasurement.correlation(gpuGrain, cpuGrain)
        print(
            String(
                format: "PRINT GRAIN vs CPU copy, amount %.2f, reduction %.1f: error median %.2g, p99 %.2g, worst %.2g; correlation %.4f",
                amount, reduction, median, p99, worst, correlation))
        return (errors, correlation)
    }

    /// At the slider's top only the fine octaves grow, so the share of the grain in blotches wider than ~8 px stays no
    /// higher than at the default (on a flat patch). Measured share (16 px blocks): default 0.0144, top 0.0119.
    @Test func sliderTopStaysFreeOfBlotches() throws {
        let scene = SceneFixtures.flat(0.25, width: 1600, height: 1200)
        let clean = try Self.cropLuma(EmulsionTestCase.render(scene, .neutral))
        func field(_ amount: Double) throws -> [Double] {
            var a = Adjustments.neutral
            (a.grain, a.seed) = (amount, 21)
            return zip(try Self.cropLuma(EmulsionTestCase.render(scene, a)), clean).map { $0 - $1 }
        }
        func blotchShare(_ g: [Double]) -> Double {
            let side = 512
            let block = 16
            var means: [Double] = []
            for by in 0..<(side / block) {
                for bx in 0..<(side / block) {
                    var sum = 0.0
                    for y in 0..<block { for x in 0..<block { sum += g[(by * block + y) * side + bx * block + x] } }
                    means.append(sum / Double(block * block))
                }
            }
            return pow(EmulsionTestCase.sd(means), 2) / pow(EmulsionTestCase.sd(g), 2)
        }
        let (atDefault, atTop) = (blotchShare(try field(FilmLook.grainAmount)), blotchShare(try field(1)))
        print(String(format: "PRINT GRAIN blotch share (16 px blocks): default %.4f, top %.4f", atDefault, atTop))
        #expect(atTop <= atDefault * 1.05)
    }

    private static func cropLuma(_ image: CIImage) -> [Double] {
        GrainMeasurement.lumaCodes(GrainMeasurement.linearCrop(image, x: 500, y: 300, size: 512))
    }

    /// Zero-mean: the grain moves no tone, only texture. Measured mean shift at mid-gray: well under half a code.
    @Test func grainKeepsTheMeanTone() throws {
        let grainy = try Self.luma(stops: 0, amount: 1, seed: 3)
        let clean = try Self.cleanLuma.get()
        let shift = EmulsionTestCase.mean(grainy) - EmulsionTestCase.mean(clean)
        print(String(format: "PRINT GRAIN mean shift at mid-gray, amount 1: %.3f codes", shift))
        #expect(abs(shift) < 0.5)
    }

    /// Strongest in the midtones (the envelope on cube-root lightness): mid-gray carries more grain than a deep shadow
    /// or a near-white highlight. Measured σ codes: shadow 0.56, mid-gray 1.77, highlight 0.30 (1200 px, grain 0.35).
    @Test func grainIsStrongestInTheMidtones() throws {
        func sd(_ stops: Double) throws -> Double { EmulsionTestCase.sd(try Self.luma(stops: stops, amount: 0.35, seed: 5)) }
        let (shadow, mid, highlight) = (try sd(-6), try sd(0), try sd(3.5))
        print(String(format: "PRINT GRAIN σ codes: shadow %.2f, mid-gray %.2f, highlight %.2f", shadow, mid, highlight))
        #expect(mid > 2 * shadow)
        #expect(mid > 1.5 * highlight)
    }
}

/// The kernels `printGrain` and `printGrainLab` on the CPU, in Float as the GPU computes them (constants as in
/// Emulsion.ci.metal and SeededHash.h, shape arguments from `PrintGrainTuning`).
enum PrintGrainReference {
    // The kernel's fixed constants, named as there; its shape constants are `PrintGrainTuning`'s approved values.
    private static let printGrainNoiseGain: Float = 1.9
    private static let printGrainToneRise = SIMD2<Float>(0.03, 0.25)
    private static let printGrainToneFall = SIMD2<Float>(0.45, 0.92)
    private static let printGrainToneTop = SIMD2<Float>(0.85, 1)
    private static let printGrainTonePeak: Float = 1.1
    private static let printGrainToneFallDepth: Float = 0.6
    private static func fract<T: SIMD>(_ v: T) -> T where T.Scalar == Float { v - v.rounded(.down) }
    private static func fract(_ v: Float) -> Float { v - v.rounded(.down) }

    static func seedOffset(_ seed: Float, _ shift: Float) -> SIMD3<Float> {
        let hi = (seed / 4096).rounded(.down)
        let lo = seed - hi * 4096 + shift
        return fract(
            fract(hi * SIMD3(0.4672177152, 0.9789207552, 0.0658319360)) + fract(lo * SIMD3(0.6180339887, 0.7548776662, 0.5698402910)))
    }

    static func hash(_ p: SIMD2<Float>, _ seed: Float, _ shift: Float) -> Float {
        var q = fract(SIMD3(p.x, p.y, p.x) * SIMD3(0.1031, 0.1030, 0.0973) + seedOffset(seed, shift))
        q += dot(q, SIMD3(q.y, q.z, q.x) + 33.33)
        return fract((q.x + q.y) * q.z) * 2 - 1
    }

    static func valueNoise(_ p: SIMD2<Float>, _ seed: Float, _ shift: Float) -> Float {
        let i = p.rounded(.down)
        let f = p - i
        let u = f * f * (3 - 2 * f)
        let a = hash(i, seed, shift)
        let b = hash(i + SIMD2(1, 0), seed, shift)
        let c = hash(i + SIMD2(0, 1), seed, shift)
        let d = hash(i + SIMD2(1, 1), seed, shift)
        let ab = a + (b - a) * u.x
        let cd = c + (d - c) * u.x
        return ab + (cd - ab) * u.y
    }

    static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - e0) / (e1 - e0)))
        return t * t * (3 - 2 * t)
    }

    static func tone(
        _ l: Float, shadowRise: Float = printGrainToneRise.y, highlightFall: Float = printGrainToneFallDepth
    ) -> Float {
        smoothstep(printGrainToneRise.x, shadowRise, l)
            * (printGrainTonePeak - highlightFall * smoothstep(printGrainToneFall.x, printGrainToneFall.y, l))
            * (1 - smoothstep(printGrainToneTop.x, printGrainToneTop.y, l))
    }

    // Named as in the kernel.
    static let printGrainToneBalanceLow: Float = 0.2
    static let printGrainToneBalanceHigh: Float = 0.8
    static let printGrainToneBalanceDepth: Float = 0.8

    static func toneBalance(_ l: Float, _ balance: Float) -> Float {
        let tilt = 2 * smoothstep(printGrainToneBalanceLow, printGrainToneBalanceHigh, l) - 1
        return max(1 + balance * tilt * printGrainToneBalanceDepth, 0)
    }

    /// Linear working-space `rgb` (opaque) at pixel (x, y) of an image with this long edge, after the grain. With
    /// `samples`, the image is a preview of a photo `reduction` times as large (kernel `printGrainPreview`): the mean grain
    /// of `samples` × `samples` of the photo's pixels under this one.
    static func grain(
        _ rgb: SIMD3<Float>, x: Int, y: Int, amount: Float, seed photoSeed: Float, longEdge: Double,
        tuning: PrintGrainTuning = PrintGrainTuning(), reduction: Float = 1, samples: Int = 1
    ) -> SIMD3<Float> {
        let cellPixels = Float(FilmLook.printGrainCell * tuning.cellScale * longEdge) * reduction
        let seed = Float(tuning.seed(for: Double(photoSeed)))
        let luma = max(dot(rgb, SIMD3(0.2126, 0.7152, 0.0722)), 0)
        let l = pow(luma, 1 / 3)
        let pixel = SIMD2(Float(x), Float(y))
        var shift = SIMD2<Float>.zero
        if samples > 1 { shift = SIMD2<Float>(hash(pixel, seed, 7.1), hash(pixel, seed, 8.9)) * 0.5 }
        var field = SIMD3<Float>.zero
        for j in 0..<samples {
            for i in 0..<samples {
                let cell = (SIMD2<Float>(Float(i), Float(j)) + 0.5) / Float(samples)
                let point: SIMD2<Float> = (pixel + cell) * reduction + shift
                field += grainField(point.rounded(.down) + 0.5, cell: max(cellPixels, 1), amount: amount, seed: seed, tuning: tuning)
            }
        }
        field /= Float(samples * samples)
        let envelope =
            tone(l, shadowRise: Float(tuning.toneShadowRise), highlightFall: Float(tuning.toneHighlightFall))
            * toneBalance(l, Float(tuning.toneBalance))
        let lc = simd_max(l + Float(tuning.strength) * min(1, cellPixels) * envelope * field, .zero)
        let ratio = luma > 1e-7 ? SIMD3((0..<3).map { pow(lc[$0] / max(l, 1e-4), 3) }) : SIMD3<Float>(repeating: 1)
        return rgb * ratio
    }

    /// The grain at the pixel centered at `e`, before its tone and strength (kernel `printGrainField`).
    private static func grainField(
        _ e: SIMD2<Float>, cell: Float, amount: Float, seed: Float, tuning: PrintGrainTuning
    ) -> SIMD3<Float> {
        let (coarseWeight, speckSpread) = (Float(tuning.coarseWeight), Float(tuning.speckSpread))
        let (fineWeight, coarseScale, knee) = (Float(tuning.fineOctaveWeight), Float(1 / tuning.coarseScale), Float(tuning.coarseKnee))
        let coarseNorm = Float(PrintGrainTuning.coarseNorm(weight: tuning.coarseWeight, fineWeight: tuning.fineOctaveWeight))
        let speckNorm = Float(PrintGrainTuning.speckNorm(spread: tuning.speckSpread, base: tuning.speckBase))
        let p = e / cell
        let fine = (valueNoise(p, seed, 0) + fineWeight * valueNoise(p * 2.03 + 17, seed, 1.7)) * printGrainNoiseGain
        let coarse = coarseWeight * printGrainNoiseGain * valueNoise(p * coarseScale + 53, seed, 2.9)
        let h = hash(e.rounded(.down), seed, 5.3) * 0.5 + 0.5
        let speck = (Float(tuning.speckBase) + speckSpread * h * h) * speckNorm
        let n = (amount * fine + min(amount, knee) * coarse) * coarseNorm * speck
        let m = SIMD3(valueNoise(p + 41, seed, 0), valueNoise(p + 83, seed, 0), valueNoise(p + 127, seed, 0)) * printGrainNoiseGain
        return n + (m - (m.x + m.y + m.z) / 3) * Float(tuning.colorHint) * amount
    }
}
