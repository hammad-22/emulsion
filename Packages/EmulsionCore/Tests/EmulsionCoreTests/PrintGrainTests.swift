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

    /// The kernel equals its CPU copy (`PrintGrainReference`) on random colors, below and above the coarse octave's knee.
    /// Measured relative error: median 4e-6, p99 2.2e-4, worst 2.7e-3 (a few pixels where the float hash rounds differently).
    @Test(arguments: [0.35, 1.0])
    func kernelMatchesItsCPUCopy(amount: Double) throws {
        let (width, height, seed) = (48, 24, 4_000_123.0)
        var rng = SplitMix(state: 11)
        let colors = (0..<(width * height)).map { _ in
            SIMD3<Float>(
                Float.random(in: 0.002...1, using: &rng), Float.random(in: 0.002...1, using: &rng), Float.random(in: 0.002...1, using: &rng)
            )
        }
        let image = Fixtures.image(width: width, height: height, space: Fixtures.linearSRGB) { x, y in colors[y * width + x] }
            .transformed(by: CGAffineTransform(translationX: 10, y: 5))
        let gpu = Fixtures.linear(try EmulsionTestCase.kernels.printGrain(image, amount: amount, seed: seed))
        let longEdge = Double(width)
        var errors: [Double] = []
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let cpu = PrintGrainReference.grain(
                    colors[i], x: x + 10, y: y + 5, amount: Float(amount), seed: Float(seed), longEdge: longEdge)
                // Relative to the pixel, as the grain multiplies it.
                errors.append(
                    simd_reduce_max(simd_abs(SIMD3<Double>(cpu) - gpu[i]) / simd_max(SIMD3<Double>(colors[i]), SIMD3(repeating: 1e-3))))
            }
        }
        errors.sort()
        let (median, p99, worst) = (errors[errors.count / 2], errors[errors.count * 99 / 100], errors.last ?? 0)
        print(
            String(
                format: "PRINT GRAIN kernel vs CPU copy, amount %.2f: relative error median %.2g, p99 %.2g, worst %.2g", amount, median,
                p99, worst))
        #expect(p99 < 1e-3)
        #expect(worst < 1e-2)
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

    /// A preview (the negative resized to 1600 px) carries the grain of the export seen at the same size: the cells
    /// follow the long edge and sub-pixel cells lose amplitude as averaging would. Measured σ ratio 0.80 (the tolerance of the original two-octave value-noise grain (before MOV-162)).
    @Test func previewAndExportCarryMatchingGrain() throws {
        var a = Adjustments.neutral
        (a.grain, a.seed) = (FilmLook.grainAmount, 9)
        let renderer = EmulsionTestCase.sharedRenderer
        let negative = Negative(image: SceneFixtures.flat(0.18, width: 4000, height: 3000), contract: .sceneReferred)
        let preview = try renderer.render(renderer.resized(negative, longestEdge: 1600), a)
        let export = try renderer.render(negative, a).lanczosScaled(by: 0.4).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1200))
        let previewSD = EmulsionTestCase.sd(EmulsionTestCase.codes(preview).map(EmulsionTestCase.luma))
        let exportSD = EmulsionTestCase.sd(EmulsionTestCase.codes(export).map(EmulsionTestCase.luma))
        print(String(format: "PRINT GRAIN σ codes: preview %.2f, export downscaled %.2f", previewSD, exportSD))
        #expect(abs(previewSD / exportSD - 1) < 0.35)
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

/// The kernel `printGrain` on the CPU, in Float as the GPU computes it (constants as in Emulsion.ci.metal and SeededHash.h).
enum PrintGrainReference {
    // The kernel's constants, named as there.
    private static let printGrainNoiseGain: Float = 1.9
    private static let printGrainStrength: Float = 0.045
    private static let printGrainCoarseScale: Float = 1 / 1.7
    private static let printGrainCoarseWeight: Float = 0.7
    private static let printGrainCoarseNorm: Float = 0.847
    private static let printGrainCoarseKnee: Float = 0.45
    private static let printGrainSpeckBase: Float = 0.55
    private static let printGrainSpeckSpread: Float = 0.9
    private static let printGrainSpeckNorm: Float = 1.122
    private static let printGrainColorHint: Float = 0.12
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

    static func tone(_ l: Float) -> Float {
        smoothstep(printGrainToneRise.x, printGrainToneRise.y, l)
            * (printGrainTonePeak - printGrainToneFallDepth * smoothstep(printGrainToneFall.x, printGrainToneFall.y, l))
            * (1 - smoothstep(printGrainToneTop.x, printGrainToneTop.y, l))
    }

    /// Linear working-space `rgb` (opaque) at pixel (x, y) of an image with this long edge, after the grain.
    static func grain(_ rgb: SIMD3<Float>, x: Int, y: Int, amount: Float, seed: Float, longEdge: Double) -> SIMD3<Float> {
        let cellPixels = Float(FilmLook.printGrainCell * longEdge)
        let correction = min(1, cellPixels)
        let luma = max(dot(rgb, SIMD3(0.2126, 0.7152, 0.0722)), 0)
        let l = pow(luma, 1 / 3)
        let p = SIMD2(Float(x) + 0.5, Float(y) + 0.5) / max(cellPixels, 1)
        let fine = (valueNoise(p, seed, 0) + 0.5 * valueNoise(p * 2.03 + 17, seed, 1.7)) * printGrainNoiseGain
        let coarse = printGrainCoarseWeight * printGrainNoiseGain * valueNoise(p * printGrainCoarseScale + 53, seed, 2.9)
        let h = hash(SIMD2(Float(x), Float(y)), seed, 5.3) * 0.5 + 0.5
        let speck = (printGrainSpeckBase + printGrainSpeckSpread * h * h) * printGrainSpeckNorm
        let unit = printGrainStrength * correction * tone(l)
        let n = (amount * fine + min(amount, printGrainCoarseKnee) * coarse) * printGrainCoarseNorm * speck
        let m = SIMD3(valueNoise(p + 41, seed, 0), valueNoise(p + 83, seed, 0), valueNoise(p + 127, seed, 0)) * printGrainNoiseGain
        let color = (m - (m.x + m.y + m.z) / 3) * printGrainColorHint * amount
        let lc = simd_max(l + unit * (n + color), .zero)
        let ratio = luma > 1e-7 ? SIMD3((0..<3).map { pow(lc[$0] / max(l, 1e-4), 3) }) : SIMD3<Float>(repeating: 1)
        return rgb * ratio
    }
}
