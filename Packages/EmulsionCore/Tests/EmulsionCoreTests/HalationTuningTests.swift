import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The lab build's halation tuning (MOV-179, `Halation+Tuning`): approved renders take the approved path bit for bit,
/// each wired field moves the render, and the tuned glow keeps its cost and caches bounded.
struct HalationTuningTests {
    private static let context = CIContext(options: Renderer.contextOptions)
    private static let clipLevel = 2.0

    /// A chromatic ramp (−5…+4 stops; neutral, warm and cool thirds) with three lamps clipped at `clipLevel`: white
    /// (hardness 1), pale (0.85, inside the hard-clip range) and warm (0.06, a soft clip), so every evidence term acts.
    private static let scene: CIImage = {
        let (width, height) = (480, 320)
        let tints: [SIMD3<Float>] = [[1, 1, 1], [1.25, 1, 0.75], [0.75, 1, 1.25]]
        let lamps: [(x: Int, light: SIMD3<Float>)] = [(60, [8, 8, 8]), (180, [8, 8, 6.8]), (300, [8, 2, 0.5])]
        return Fixtures.image(width: width, height: height, space: SceneFixtures.linear) { x, y in
            if let lamp = lamps.first(where: { hypot(Float(x - $0.x), Float(y - height / 2)) < 5 }) { return lamp.light }
            let stops = -5 + 9 * Float(x) / Float(width - 1)
            return 0.18 * pow(2, stops) * tints[min(2, y * 3 / height)]
        }
    }()

    /// Halation on, with the clipped-highlight estimate, no grain.
    private static let look: Adjustments = {
        var a = Adjustments.neutral
        (a.halation, a.backing, a.highlightEnergyStops) = (1, .unbacked, 8)
        return a
    }()

    private static func pixels(_ tuning: LabTuning?, _ a: Adjustments = look) throws -> [UInt16] {
        let negative = Negative(image: scene, contract: .sceneReferred, clipLevel: clipLevel)
        let renderer = EmulsionTestCase.sharedRenderer
        let image = try tuning.map { try renderer.render(negative, a, tuning: $0) } ?? renderer.render(negative, a)
        let (width, height) = (Int(image.extent.width), Int(image.extent.height))
        var halves = [UInt16](repeating: 0, count: width * height * 4)
        context.render(
            image, toBitmap: &halves, rowBytes: width * 8, bounds: image.extent, format: .RGBAh, colorSpace: Renderer.workingSpace)
        return halves
    }

    private static func tuned(_ move: (inout HalationTuning) -> Void) -> LabTuning {
        var t = LabTuning()
        move(&t.halation)
        return t
    }

    @Test func approvedTuningRendersTheApprovedHalation() throws {
        #expect(HalationTuning.approved == HalationTuning())
        #expect(try Self.pixels(.approved) == Self.pixels(nil))
        let k = Halation.kernelArguments(for: FilmLook.stock, amount: 0.6, backing: .remJet, tuning: .approved)
        #expect(k == Halation.kernelArguments(for: FilmLook.stock, amount: 0.6, backing: .remJet))
    }

    /// One wired field moved off its approved value.
    enum WiredMove: String, CaseIterable, Sendable {
        case returnGain, baseThickness, forwardExponent, supportRadius, frameWidth, greenShare, softClip, extendedArea,
            litSurroundLower, litSurroundUpper, hardClipLower, hardClipUpper

        func apply(to t: inout HalationTuning) {
            switch self {
            case .returnGain: t.returnGainStops = 1
            case .baseThickness: t.baseThicknessMillimetres = 0.16
            case .forwardExponent: t.forwardExponent = 6
            case .supportRadius: t.supportRadiusMillimetres = 0.8
            case .frameWidth: t.frameWidthMillimetres = 24
            case .greenShare: t.greenShare = 0.2
            case .softClip: t.softClipStops = 2
            case .extendedArea: t.extendedAreaStops = 6
            case .litSurroundLower: t.litSurroundLower = 0.01
            case .litSurroundUpper: t.litSurroundUpper = 0.6
            case .hardClipLower: t.hardClipLower = 0
            case .hardClipUpper: t.hardClipUpper = 0.8
            }
        }
    }

    @Test(arguments: WiredMove.allCases)
    func aWiredFieldMovesTheRenderAndComesBack(move: WiredMove) throws {
        var tuning = LabTuning()
        move.apply(to: &tuning.halation)
        let approved = try Self.pixels(.approved)
        #expect(try Self.pixels(tuning) != approved)
        tuning.halation = HalationTuning()
        #expect(try Self.pixels(tuning) == approved)
    }

    /// The start and full shares set the clipped light, measured once per photo outside the render, so the render
    /// doesn't read them yet (the lab marks them "Not yet rendered.").
    @Test func theClipSharesAreNotRendered() throws {
        let tuning = Self.tuned { ($0.highlightStartShare, $0.highlightFullShare) = (0.6, 0.7) }
        #expect(try Self.pixels(tuning) == Self.pixels(.approved))
    }

    /// +1 stop of return doubles k, so the added layer exposure ΔE = k(G − E)/(1 + k) grows by 2(1 + k)/(1 + 2k):
    /// ×1.995 at the stock's k (0.005). Measured on the red layer around the white lamp, through the glow.
    @Test func returnGainOfOneStopDoublesTheAddedExposure() throws {
        let model = FilmLook.stock
        func k(_ stops: Double) -> SIMD3<Double> {
            var t = HalationTuning()
            t.returnGainStops = stops
            let v = Halation.kernelArguments(for: model, amount: 1, backing: .unbacked, tuning: t)[0]
            return SIMD3(Double(v.x), Double(v.y), Double(v.z))
        }
        #expect(k(1) == 2 * k(0) && k(-2) == k(0) / 4)
        let glow = Fixtures.linear(try EmulsionTestCase.kernels.halationGlow(of: Self.scene, model: model, saturation: 1))
        let exposure = HalationTests.layerExposure(Self.scene, .neutral)
        func added(_ k: SIMD3<Double>) -> Double {
            zip(exposure, glow).map { Halation.exposureWithHalation($0, glow: simd_max($1, .zero), layerReturn: k).x - $0.x }
                .map(abs).reduce(0, +)
        }
        let ratio = added(k(1)) / added(k(0))
        let expected = 2 * (1 + k(0).x) / (1 + 2 * k(0).x)
        print(String(format: "HALATION TUNING return +1 stop: added exposure ×%.4f (expected %.4f)", ratio, expected))
        #expect(abs(ratio - expected) < 1e-6)
    }

    /// The radius (mm) where a point source's red glow peaks, from the radial mean of the tuned glow at `size` px.
    private static func ringRadius(_ tuning: HalationTuning, size: Int = 1600) throws -> (millimetres: Double, pixels: Double) {
        // One pixel lit: radius 0.25 is 1 px at 1600 px (the fixture scales it by size / 400).
        let point = SceneFixtures.highlightPoint(size: size, radius: 0.25 * 1600 / Float(size), level: 400)
        let glow = Fixtures.linear(
            try EmulsionTestCase.kernels.halationGlow(of: point, model: FilmLook.stock, saturation: 1, tuning: tuning))
        var sums = [Double](repeating: 0, count: size / 2)
        var counts = sums
        for y in 0..<size {
            for x in 0..<size {
                let r = Int(hypot(Double(x - size / 2), Double(y - size / 2)).rounded())
                guard r < sums.count else { continue }
                sums[r] += glow[y * size + x].x
                counts[r] += 1
            }
        }
        let means = zip(sums, counts).map { $0 / max($1, 1) }
        // Past the source's own few pixels, whose glow is the profile's inner plateau.
        let peak = means.indices.dropFirst(3).max { means[$0] < means[$1] } ?? 0
        let millimetresPerPixel = tuning.frameWidthMillimetres / Double(size)
        return (Double(peak) * millimetresPerPixel, Double(peak))
    }

    /// The ring peaks at the critical angle's radius 2t/√(n² − 1) (`Halation.peakRadiusMillimetres` for the approved
    /// t), so it scales with the base thickness: against the approved base's measured ring, within 5% of the thickness
    /// ratio, and within 0.05 mm of the prediction (the 40 µm grid and its bilinear return put the measured ring
    /// 0.014–0.030 mm outside it; measured ratios 0.818 and 1.457 for 0.787 and 1.417).
    @Test(arguments: [0.1, 0.18])
    func baseThicknessMovesTheRingAsPredicted(thickness: Double) throws {
        var t = HalationTuning()
        t.supportRadiusMillimetres = 1
        let approvedRing = try Self.ringRadius(t).millimetres
        t.baseThicknessMillimetres = thickness
        let ratio = thickness / Halation.baseThicknessMillimetres
        let measured = try Self.ringRadius(t).millimetres
        print(
            String(
                format: "HALATION TUNING base %.3f mm: ring at %.3f mm (×%.3f of the approved base's), predicted %.3f mm (×%.3f)",
                thickness, measured, measured / approvedRing, Halation.peakRadiusMillimetres * ratio, ratio))
        #expect(abs(measured / approvedRing / ratio - 1) < 0.05)
        #expect(abs(measured - Halation.peakRadiusMillimetres * ratio) < 0.05)
    }

    /// Frame width sets millimetres per pixel in the glow only: a narrower frame makes the same ring wider in pixels,
    /// inversely (within a pixel).
    @Test func frameWidthScalesTheRingInPixelsInversely() throws {
        var narrow = HalationTuning()
        (narrow.frameWidthMillimetres, narrow.supportRadiusMillimetres) = (24, 0.6)
        var wide = narrow
        wide.frameWidthMillimetres = 36
        let (narrowRing, wideRing) = (try Self.ringRadius(narrow).pixels, try Self.ringRadius(wide).pixels)
        print(String(format: "HALATION TUNING ring: %.0f px at 24 mm, %.0f px at 36 mm", narrowRing, wideRing))
        #expect(abs(narrowRing - wideRing * 36 / 24) <= 1.5)
        #expect(Halation.millimetresPerPixel(longEdge: 1600) == FilmLook.frameWidthMillimetres / 1600)
    }

    /// The green layer's return is the tuned share of red's, so the glow's added green-to-red ratio follows it.
    @Test func greenShareSetsTheGreenToRedReturn() throws {
        for share in [0.0, 0.2, 0.5] {
            var t = HalationTuning()
            t.greenShare = share
            let k = Halation.kernelArguments(for: FilmLook.stock, amount: 1, backing: .unbacked, tuning: t)[0]
            #expect(abs(Double(k.y / k.x) - share) < 1e-12)
        }
        func isolated(_ tuning: LabTuning) throws -> SIMD3<Double> {
            let negative = Negative(image: Self.scene, contract: .sceneReferred, clipLevel: Self.clipLevel)
            let view = try EmulsionTestCase.sharedRenderer.render(
                negative, Self.look, isolating: .halation, gainStops: 4, tuning: tuning)
            return Fixtures.linear(view).map { simd_abs($0 - LabIsolatedEffect.flatValue) }.reduce(.zero, +)
        }
        let stock = try isolated(.approved)
        let greener = try isolated(Self.tuned { $0.greenShare = 0.5 })
        print(String(format: "HALATION TUNING isolated G/R: stock %.3f, share 0.5 %.3f", stock.y / stock.x, greener.y / greener.x))
        #expect(greener.y / greener.x > 2 * stock.y / stock.x)
    }

    /// The tuned kernel copies the approved integration: at the approved fields it equals the approved weights.
    @Test func theTunedKernelAtTheApprovedFieldsIsTheApprovedKernel() {
        var t = HalationTuning()
        t.returnGainStops = 1
        let tuned = Halation.tunedKernelWeights(pitchMillimetres: Halation.workingPitchMillimetres, tuning: t)
        let approved = Halation.kernelWeights(pitchMillimetres: Halation.workingPitchMillimetres)
        #expect(tuned.radius == approved.radius && tuned.values == approved.values)
    }

    /// The tuned glow takes the soft-clip share again from the clipped light's colour (`tunedClippedLight`): at the
    /// approved soft-clip fields that reproduces the measured share (alpha) and keeps the colour, so a moved soft-clip
    /// field changes only the share.
    @Test func theRetakenSoftClipShareAtTheApprovedFieldsIsTheMeasuredOne() throws {
        let kernels = EmulsionTestCase.kernels
        let light = try kernels.clippedLight(of: Self.scene, clipLevel: Self.clipLevel)
        let retaken = try kernels.run(
            kernels.highlightClippedLight, light.extent,
            [
                light.settingAlphaOne(in: light.extent), CIVector(Halation.wholeClippedLight),
                CIVector(Halation.tunedSoftClipArgument(HalationTuning())),
            ])
        let (measured, again) = (HighlightEnergyTests.rgba(light), HighlightEnergyTests.rgba(retaken))
        let worst =
            zip(measured, again).map { simd_reduce_max(simd_abs($0 - $1) / simd_max(simd_abs($0), SIMD4(repeating: 1e-3))) }
            .max() ?? .infinity
        print(String(format: "HALATION TUNING retaken soft-clip share at the approved fields: worst relative error %.2e", worst))
        #expect(worst < 1e-3)
        #expect(measured.contains { $0.w > 0 && $0.w < $0.x + $0.y + $0.z - 1e-3 })
    }

    /// At the support's extremes the tuned grid keeps the kernel within `maximumTunedKernelRadius` taps.
    @Test(arguments: [HalationTuning.supportRadiusMillimetresRange.lowerBound, 0.5, 0.8, 1.0])
    func theTapCountStaysCapped(support: Double) {
        var t = HalationTuning()
        (t.supportRadiusMillimetres, t.baseThicknessMillimetres) = (support, HalationTuning.baseThicknessMillimetresRange.upperBound)
        let pitch = Halation.tunedWorkingPitch(Halation.workingPitchMillimetres, tuning: t)
        let radius = Halation.tunedKernelWeights(pitchMillimetres: pitch, tuning: t).radius
        print(String(format: "HALATION TUNING support %.2f mm: pitch %.4f mm, radius %d taps", support, pitch, radius))
        #expect(radius <= Halation.maximumTunedKernelRadius)
        #expect(Double(radius) * pitch >= support - pitch)
    }

    @Test func theTunedKernelCacheStaysBounded() {
        for i in 0..<100 {
            var t = HalationTuning()
            t.baseThicknessMillimetres = 0.08 + 0.0012 * Double(i)
            _ = Halation.tunedKernelWeights(pitchMillimetres: 0.05, tuning: t)
        }
        #expect(Halation.tunedKernelCacheCount <= Halation.cachedTunedKernels)
    }

    /// Equal edges, which clamping allows, become a narrow step, not a division by zero in the kernels' smoothstep.
    @Test(arguments: [0.0, 0.5, 1.0])
    func equalEdgesRenderFinite(edge: Double) throws {
        let tuning = Self.tuned {
            ($0.hardClipLower, $0.hardClipUpper, $0.litSurroundLower, $0.litSurroundUpper) = (edge, edge, edge, edge)
        }.clamped()
        let evidence = [Halation.tunedSoftClipArgument(tuning.halation), Halation.tunedLitArgument(tuning.halation)]
        #expect(evidence.allSatisfy { $0.z - $0.y >= Halation.minimumEdgeSeparation * 0.999 })
        let negative = Negative(image: Self.scene, contract: .sceneReferred, clipLevel: Self.clipLevel)
        let rendered = Fixtures.linear(try EmulsionTestCase.sharedRenderer.render(negative, Self.look, tuning: tuning))
        #expect(rendered.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
    }
}
