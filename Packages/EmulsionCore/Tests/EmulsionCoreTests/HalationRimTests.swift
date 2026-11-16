import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The halation rim against the owner's film (docs/FILM-THEORY.md §6.1): lamps and tubes get a saturated rim of a fixed
/// width; lit surfaces, gaps between many sources and unclipped reflections get none. Night Glow without grain.
@Suite(.serialized)
struct HalationRimTests {
    static var nightGlow: Adjustments {
        var a = CuratedLooks.nightGlow
        a.grain = 0
        return a
    }

    /// (i) Lamps and tubes on dark ground. Film: half-width 0.28–0.31 mm (accepted 0.16–0.37) for any source size,
    /// gone by 0.45–0.55 mm, peak 60–120 codes, red at the core's edge ≥ 60% of the peak. The lamp energy is calibrated
    /// on real night photos (docs/FILM-THEORY.md §6.1; the owner's pick, 16 Nov 2026), where most sources must stay
    /// faint, so a source's rim follows its clipped area: the 0.06 mm lamp is faint (measured 25 codes; held to the width
    /// only), the 0.15 mm lamp at 78 and the thick sources over the film's 120 (the red layer saturates). Measured:
    /// half-width 0.300–0.325 mm, gone 0.475–0.500 mm, peak 78–159, edge 64–100%.
    @Test func lampsAndTubesGetAFilmRim() throws {
        let excess = try HalationRim.redExcess(HalationRim.scene(HalationRim.standardSources), Self.nightGlow)
        let profiles = HalationRim.standardSources.map { ($0.shape, HalationRim.profile(excess, around: $0)) }
        let widths = profiles.compactMap { $0.1.halfWidth }
        #expect(widths.count == profiles.count, "every source has a half-width")
        let mean = widths.reduce(0, +) / Double(max(widths.count, 1))
        for (shape, profile) in profiles {
            print("HALATION rim \(shape): \(profile)")
            let half = try #require(profile.halfWidth, "\(shape)")
            #expect((0.16...0.37).contains(half), "\(shape) half-width \(half) mm")
            #expect(abs(half / mean - 1) <= 0.15, "\(shape) half-width \(half) mm against the mean \(mean)")
            #expect((profile.gone ?? 1) <= 0.55, "\(shape) gone at \(profile.gone ?? .nan) mm")
            guard shape != .lamp(diameter: 0.06) else { continue }
            #expect((50...165).contains(profile.peak), "\(shape) peak \(profile.peak) codes")
            #expect(profile.edgeShare >= 0.55, "\(shape) edge \(profile.edgeShare) of the peak")
        }
    }

    /// A clipped speck of 2 × 2 px at preview scale (30 µm, a specular glint) gets no visible rim beside a 0.15 mm lamp:
    /// the ring spreads its little light over the whole ring. Measured: speck 8.4 codes, lamp 76.
    @Test func pinpointGetsNoRim() throws {
        let mm = Halation.millimetresPerPixel(longEdge: Double(HalationRim.width))
        let (sx, sy) = (HalationRim.width / 3, HalationRim.height / 2)
        let speck = HalationRim.Source(shape: .lamp(diameter: 2 * mm), x: Double(sx) + 1, y: Double(sy) + 1)
        let lamp = HalationRim.Source(shape: .lamp(diameter: 0.15), x: Double(2 * HalationRim.width / 3), y: Double(sy))
        let scene = Fixtures.image(width: HalationRim.width, height: HalationRim.height, space: SceneFixtures.linearP3) { x, y in
            let inSpeck = (sx...sx + 1).contains(x) && (sy...sy + 1).contains(y)
            return inSpeck || lamp.inside(x, y) ? SIMD3(repeating: Float(HalationRim.clip)) : SIMD3(repeating: HalationRim.ground)
        }
        let excess = try HalationRim.redExcess(scene, Self.nightGlow)
        let speckRim = HalationRim.profile(excess, around: speck).peak
        let lampRim = HalationRim.profile(excess, around: lamp).peak
        print(String(format: "HALATION pinpoint %.1f codes, 0.15 mm lamp %.1f", speckRim, lampRim))
        #expect(speckRim < 10, "pinpoint rim \(speckRim) codes")
        #expect(lampRim >= 50, "lamp rim \(lampRim) codes")
    }

    /// The red change of `scene` (clip level `clip`) with Night Glow's halation over without, per pixel, in codes.
    static func redChange(_ scene: CIImage, clip: Double) throws -> [SIMD3<Double>] {
        let negative = Negative(image: scene, contract: .sceneReferred, clipLevel: clip)
        var off = Self.nightGlow
        off.halation = 0
        let renderer = EmulsionTestCase.sharedRenderer
        return zip(
            EmulsionTestCase.codes(try renderer.render(negative, Self.nightGlow)),
            EmulsionTestCase.codes(try renderer.render(negative, off))
        ).map { $0 - $1 }
    }

    static let (width, height) = (HalationRim.width, HalationRim.height)
    static let mmPerPixel = Halation.millimetresPerPixel(longEdge: Double(HalationRim.width))

    /// (ii) 40 clipped bars (0.15 mm × 4 mm, 1.4 mm apart) on mid-gray: the gray between them, beyond the kernel's
    /// 0.5 mm, is unchanged (a long tail would lift it). Measured: worst 0.014 codes.
    @Test func grayBetweenManySourcesIsUnchanged() throws {
        let (bar, gap, length) = (0.15, 1.4, 4.0)
        let pitch = bar + gap
        let x0 = (Double(Self.width) * Self.mmPerPixel - 40 * pitch) / 2
        func barDistance(_ x: Int, _ y: Int) -> Double? {
            let mx = (Double(x) + 0.5) * Self.mmPerPixel - x0
            let my = abs((Double(y) + 0.5) * Self.mmPerPixel - Double(Self.height) * Self.mmPerPixel / 2)
            guard mx > -gap, mx < 40 * pitch, my < length / 2 else { return nil }
            let within = mx - (mx / pitch).rounded(.down) * pitch
            return within < bar ? 0 : min(within - bar, pitch - within)
        }
        let scene = Fixtures.image(width: Self.width, height: Self.height, space: SceneFixtures.linearP3) { x, y in
            barDistance(x, y) == 0 ? SIMD3(repeating: Float(HalationRim.clip)) : SIMD3(0.2, 0.18, 0.15)
        }
        let change = try Self.redChange(scene, clip: HalationRim.clip)
        var worst = 0.0
        for y in 0..<Self.height {
            for x in 0..<Self.width {
                guard let d = barDistance(x, y), d > 0.6 else { continue }
                worst = max(worst, simd_reduce_max(simd_abs(change[y * Self.width + x])))
            }
        }
        print(String(format: "HALATION between 40 bars: worst %.3f codes", worst))
        #expect(worst < 1, "the gray between the bars moved \(worst) codes")
    }

    /// (iii) A clipped field 6 stops over a dark occluder: a rim on the occluder's side only (the extended area's boost,
    /// `highlightEnergyExtendedStops`), the field unchanged. Measured: rim 7.7 codes of red excess, field 0.39 codes.
    @Test func brightFieldRimsOnlyTheDarkSide() throws {
        let clip = HalationRim.clip
        let scene = Fixtures.image(width: Self.width, height: Self.height, space: SceneFixtures.linearP3) { x, _ in
            x < Self.width / 2 ? SIMD3(repeating: Float(clip)) : SIMD3(repeating: Float(clip / 64))
        }
        let change = try Self.redChange(scene, clip: clip)
        let row = Self.height / 2
        let field = (0..<(Self.width / 2 - 1)).map { simd_reduce_max(simd_abs(change[row * Self.width + $0])) }.max() ?? 0
        let rim = (Self.width / 2..<Self.width).map { x in
            let c = change[row * Self.width + x]
            return c.x - (c.y + c.z) / 2
        }
        let rimPeak = rim.prefix(Int(0.3 / Self.mmPerPixel)).max() ?? 0
        let far = rim.dropFirst(Int(0.6 / Self.mmPerPixel)).map(abs).max() ?? 0
        print(String(format: "HALATION bright field: rim %.1f codes, field %.2f, beyond 0.6 mm %.2f", rimPeak, field, far))
        #expect(rimPeak >= 5, "rim \(rimPeak) codes on the dark side")
        #expect(field < 1, "the bright field moved \(field) codes")
        #expect(far < 1, "red \(far) codes beyond the rim")
    }

    /// A clipped patch (0.5 × 0.3 mm, a cloud's brightest part) inside a bright, unclipped field 4 stops over mid-gray:
    /// a patch inside a bright area is not a lamp, so it gets no boost and no red. Measured: 0.0 codes.
    @Test func clippedPatchInBrightFieldGetsNoRed() throws {
        let clip = 8.0
        let field = SIMD3<Float>(repeating: Float(0.18 * 16))
        let (cx, cy) = (Double(Self.width) / 2, Double(Self.height) / 2)
        let scene = Fixtures.image(width: Self.width, height: Self.height, space: SceneFixtures.linearP3) { x, y in
            let dx = abs(Double(x) + 0.5 - cx) * Self.mmPerPixel
            let dy = abs(Double(y) + 0.5 - cy) * Self.mmPerPixel
            return dx < 0.25 && dy < 0.15 ? SIMD3(repeating: Float(clip)) : field
        }
        let change = try Self.redChange(scene, clip: clip)
        let worst = change.map { $0.x - ($0.y + $0.z) / 2 }.map(abs).max() ?? 0
        print(String(format: "HALATION clipped patch in a bright field: worst red excess %.2f codes", worst))
        #expect(worst < 1, "red excess \(worst) codes")
    }

    /// (iv) A sunlit interior: a window 3.5 stops over the room, below the clip: no red change. Measured: 0.37 codes.
    @Test func sunlitInteriorGetsNoRed() throws {
        let room = SIMD3<Float>(0.2, 0.17, 0.13)
        let window = SIMD3<Float>(1.6, 2.0, 2.4)
        let scene = Fixtures.image(width: Self.width, height: Self.height, space: SceneFixtures.linearP3) { x, y in
            abs(x - Self.width / 2) < Self.width / 6 && abs(y - Self.height / 2) < Self.height / 4 ? window : room
        }
        let change = try Self.redChange(scene, clip: 4)
        let worst = change.map { $0.x - ($0.y + $0.z) / 2 }.map(abs).max() ?? 0
        print(String(format: "HALATION sunlit interior: worst red excess %.2f codes", worst))
        #expect(worst < 1, "red excess \(worst) codes")
    }

    /// (v) An unclipped reflection (half the clip level) 1.5 mm from a clipped tube: the tube gets its rim, the
    /// reflection none. Measured: tube 107.5 codes, reflection 1.1 codes.
    @Test func unclippedReflectionGetsNoRim() throws {
        let tube = HalationRim.Source(shape: .tube(thickness: 0.3), x: Double(Self.width) / 2, y: Double(Self.height) / 2)
        let reflection = HalationRim.Source(
            shape: .tube(thickness: 0.3), x: Double(Self.width) / 2, y: Double(Self.height) / 2 + 1.5 / Self.mmPerPixel)
        let scene = Fixtures.image(width: Self.width, height: Self.height, space: SceneFixtures.linearP3) { x, y in
            if tube.inside(x, y) { return SIMD3(repeating: Float(HalationRim.clip)) }
            if reflection.inside(x, y) { return SIMD3(repeating: Float(HalationRim.clip / 2)) }
            return SIMD3(repeating: HalationRim.ground)
        }
        let excess = try HalationRim.redExcess(scene, Self.nightGlow)
        let tubeRim = HalationRim.profile(excess, around: tube).peak
        let reflectionRim = HalationRim.profile(excess, around: reflection).values.prefix(16).max() ?? 0
        print(String(format: "HALATION tube rim %.1f codes, reflection %.1f", tubeRim, reflectionRim))
        #expect(tubeRim >= 60)
        #expect(reflectionRim < 10, "the reflection's rim \(reflectionRim) codes")
    }
}
