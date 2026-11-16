import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// The working grid's pitch compared (opt-in: EMULSION_HALATION_PROBE=1): rim half-width, its outer edge's 10–90%
/// width, the jitter with the source's position against the grid and 0°/45° anisotropy, on a 0.15 mm lamp and a
/// 0.06 mm tube at 2400 px (15 µm pixels), against a convolution at the image's own pixels; and the glow's cost.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EMULSION_HALATION_PROBE"] != nil), .serialized)
struct HalationPitchProbe {
    static let (width, height) = (2400, 1600)
    static let mm = Halation.millimetresPerPixel(longEdge: Double(width))

    /// An anti-aliased source (4 × 4 samples per pixel): clipped light where `inside` holds, dark ground elsewhere.
    static func scene(_ inside: (Double, Double) -> Bool, near: CGRect) -> CIImage {
        Fixtures.image(width: width, height: height, space: SceneFixtures.linearP3) { x, y in
            guard near.contains(CGPoint(x: x, y: y)) else { return SIMD3(repeating: HalationRim.ground) }
            var covered = 0
            for sy in 0..<4 {
                for sx in 0..<4 where inside(Double(x) + (Double(sx) + 0.5) / 4, Double(y) + (Double(sy) + 0.5) / 4) { covered += 1 }
            }
            let share = Float(covered) / 16
            return SIMD3(repeating: share * Float(HalationRim.clip) + (1 - share) * HalationRim.ground)
        }
    }

    /// Red excess of Night Glow's film print (no local tone, no grain) with the glow at `pitch`, minus without halation.
    static func excess(_ scene: CIImage, pitch: Double) throws -> [Double] {
        let renderer = EmulsionTestCase.sharedRenderer
        let negative = Negative(image: scene, contract: .sceneReferred, clipLevel: HalationRim.clip)
        var a = HalationRimTests.nightGlow
        (a.highlights, a.shadows) = (0, 0)
        a = a.clamped()
        let energy = try #require(Halation.highlightEnergy(stops: a.highlightEnergyStops, clipLevel: HalationRim.clip))
        let highlights = try renderer.kernels.clippedHighlights(of: scene, clipLevel: HalationRim.clip)
        let glow = try renderer.kernels.halationGlow(
            of: scene, model: a.model, saturation: a.printSaturation, estimate: (energy, highlights), pitch: pitch)
        var off = a
        off.halation = 0
        let on = EmulsionTestCase.codes(try renderer.filmPrint(negative, glow: glow, a))
        let without = EmulsionTestCase.codes(try renderer.filmPrint(negative, glow: nil, off))
        return zip(on, without).map { ($0.x - ($0.y + $0.z) / 2) - ($1.x - ($1.y + $1.z) / 2) }
    }

    /// Profile along a ray from (cx, cy) in direction (dx, dy) (unit steps in pixels), against distance in mm from
    /// `edge` mm, sampled at whole pixels; returns half-width and the outer edge's 10–90% width, interpolated.
    static func widths(_ e: [Double], cx: Double, cy: Double, dx: Int, dy: Int, edge: Double) -> (half: Double, edge: Double) {
        var samples: [(d: Double, v: Double)] = []
        for i in 0..<60 {
            let x = Int(cx.rounded(.down)) + i * dx
            let y = Int(cy.rounded(.down)) + i * dy
            let d = hypot(Double(x) + 0.5 - cx, Double(y) + 0.5 - cy) * mm - edge
            if d >= 0 { samples.append((d, e[y * width + x])) }
        }
        let peakIndex = samples.indices.max { samples[$0].v < samples[$1].v } ?? 0
        let peak = samples[peakIndex].v
        func fall(_ share: Double) -> Double {
            for i in peakIndex..<(samples.count - 1) where samples[i + 1].v < share * peak {
                let (a, b) = (samples[i], samples[i + 1])
                return a.d + (a.v - share * peak) / (a.v - b.v) * (b.d - a.d)
            }
            return .nan
        }
        return (fall(0.5), fall(0.1) - fall(0.9))
    }

    @Test func comparePitches() throws {
        let radius = 0.075 / Self.mm
        let thickness = 0.06 / Self.mm
        for pitch in [0.015, 0.04, 0.075] {
            var lamp: [(Double, Double, Double, Double)] = []
            for phase in [0.0, 0.25, 0.5, 0.75] {
                let shift = phase * max(pitch, 0.04) / Self.mm
                let (cx, cy) = (Double(Self.width / 2) + shift, Double(Self.height / 2) + shift)
                let near = CGRect(x: cx - 20, y: cy - 20, width: 40, height: 40)
                let e = try Self.excess(Self.scene({ hypot($0 - cx, $1 - cy) < radius }, near: near), pitch: pitch)
                let across = Self.widths(e, cx: cx, cy: cy, dx: 1, dy: 0, edge: 0.075)
                let diagonal = Self.widths(e, cx: cx, cy: cy, dx: 1, dy: 1, edge: 0.075)
                lamp.append((across.half, diagonal.half, across.edge, diagonal.edge))
            }
            var tube: [(Double, Double)] = []
            for phase in [0.0, 0.25, 0.5, 0.75] {
                let cy = Double(Self.height / 2) + phase * max(pitch, 0.04) / Self.mm
                let near = CGRect(x: 0, y: cy - 20, width: Double(Self.width), height: 40)
                let e = try Self.excess(
                    Self.scene({ abs($1 - cy) < thickness / 2 && abs($0 - Double(Self.width / 2)) < 1.5 / Self.mm }, near: near),
                    pitch: pitch)
                let w = Self.widths(e, cx: Double(Self.width / 2), cy: cy, dx: 0, dy: 1, edge: 0.03)
                tube.append((w.half, w.edge))
            }
            func range(_ v: [Double]) -> String { String(format: "%.3f–%.3f", v.min() ?? .nan, v.max() ?? .nan) }
            print(
                "PITCH \(pitch) mm: lamp half 0° \(range(lamp.map(\.0))) 45° \(range(lamp.map(\.1))), edge 10–90% 0° \(range(lamp.map(\.2))) 45° \(range(lamp.map(\.3))); tube half \(range(tube.map(\.0))), edge \(range(tube.map(\.1)))"
            )
        }
    }

    @Test func glowCost() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        for (w, h) in [(1600, 1067), (8064, 6048)] {
            let scene = Fixtures.image(width: 64, height: 48, space: SceneFixtures.linear) { x, y in
                SIMD3(Float(x) / 16, Float(y) / 24, 0.18)
            }
            .samplingLinear().transformed(by: CGAffineTransform(scaleX: CGFloat(w) / 64, y: CGFloat(h) / 48))
            .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
            let source = try renderer.materialize(Negative(image: scene, contract: .sceneReferred)).image
            for pitch in [0.04, 0.075] {
                var times: [Double] = []
                for _ in 0..<6 {
                    let start = ContinuousClock.now
                    let glow = try renderer.kernels.halationGlow(of: source, model: FilmLook.stock, saturation: 1, pitch: pitch)
                    _ = try renderer.materialize(Negative(image: glow, contract: .sceneReferred))
                    let elapsed = ContinuousClock.now - start
                    times.append(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
                }
                print(String(format: "PITCH cost %dx%d at %.3f mm: median %.1f ms", w, h, pitch, times.dropFirst().sorted()[2]))
            }
        }
    }
}
