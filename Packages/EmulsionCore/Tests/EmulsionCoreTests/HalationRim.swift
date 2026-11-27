import CoreImage
import EmulsionFixtures
import Foundation
import simd

@testable import EmulsionCore

/// Synthetic lamps and tubes on a dark frame and the rim measured around them as the owner's film was measured
/// (docs/FILM-THEORY.md §6.1): red excess E = R − (G + B)/2 in display codes, halation on minus off, against the
/// distance from the source's edge in mm on the film.
struct HalationRim {
    /// Frame size in pixels: the long edge spans `FilmLook.frameWidthMillimetres` (15 µm per pixel).
    static let width = 2400
    static let height = 1600
    static let clip = 2.0
    /// The dark ground around the sources (scene-linear, about 4.2 stops under mid-gray).
    static let ground: Float = 0.01
    /// Film-plane mm per pixel of the frame.
    static let millimetresPerPixel = Halation.millimetresPerPixel(longEdge: Double(width))
    /// Profile bins, as in the film measurement.
    static let binMillimetres = 0.025

    enum Shape: Equatable {
        /// A round lamp of this diameter.
        case lamp(diameter: Double)
        /// A horizontal tube of this thickness, 3 mm long; measured along its middle third.
        case tube(thickness: Double)

        var size: Double {
            switch self {
            case .lamp(let d), .tube(let d): d
            }
        }
    }

    struct Source {
        let shape: Shape
        /// Centre in pixels.
        let x: Double
        let y: Double
        /// Distance (mm) of pixel (px, py) from the source's edge; nil where it isn't measured (tube ends).
        func distance(_ px: Int, _ py: Int) -> Double? {
            let mm = HalationRim.millimetresPerPixel
            let dx = (Double(px) + 0.5 - x) * mm
            let dy = (Double(py) + 0.5 - y) * mm
            switch shape {
            case .lamp(let d): return hypot(dx, dy) - d / 2
            case .tube(let t):
                guard abs(dx) < 1.5 else { return nil }
                return abs(dx) < 0.5 || abs(dy) < t / 2 ? abs(dy) - t / 2 : nil
            }
        }
        func inside(_ px: Int, _ py: Int) -> Bool { (distance(px, py) ?? 1) < 0 }
    }

    /// The six standard sources: lamps and tubes 0.06, 0.15 and 0.5 mm, 5 mm apart on the frame's middle row (so a
    /// flipped readback measures the same sources).
    static let standardSources: [Source] = {
        let shapes: [Shape] =
            [.lamp(diameter: 0.06), .lamp(diameter: 0.15), .lamp(diameter: 0.5)]
            + [.tube(thickness: 0.06), .tube(thickness: 0.15), .tube(thickness: 0.5)]
        let pitch = 5 / millimetresPerPixel
        return shapes.enumerated().map { i, shape in
            Source(shape: shape, x: Double(width) / 2 + (Double(i) - 2.5) * pitch, y: Double(height) / 2)
        }
    }()

    static func scene(_ sources: [Source]) -> CIImage {
        Fixtures.image(width: width, height: height, space: SceneFixtures.linearP3) { x, y in
            sources.contains { $0.inside(x, y) } ? SIMD3(repeating: Float(clip)) : SIMD3(repeating: ground)
        }
    }

    /// Red excess per pixel of `a` with its halation over the same render without it, and the render's codes.
    static func redExcess(_ scene: CIImage, _ a: Adjustments) throws -> [Double] { try rendered(scene, a).excess }

    static func rendered(_ scene: CIImage, _ a: Adjustments) throws -> (excess: [Double], codes: [SIMD3<Double>]) {
        let (on, off) = try onAndOff(Negative(image: scene, contract: .sceneReferred, clipLevel: clip), a)
        return (zip(on, off).map { redExcess($0) - redExcess($1) }, on)
    }

    /// Display codes of `negative` rendered with `a` and with the same edit's halation off.
    static func onAndOff(_ negative: Negative, _ a: Adjustments) throws -> (on: [SIMD3<Double>], off: [SIMD3<Double>]) {
        var off = a
        off.halation = 0
        let renderer = EmulsionTestCase.sharedRenderer
        return (EmulsionTestCase.codes(try renderer.render(negative, a)), EmulsionTestCase.codes(try renderer.render(negative, off)))
    }

    /// Red excess R − (G + B)/2 of display codes, as the film's rims were measured.
    static func redExcess(_ codes: SIMD3<Double>) -> Double { codes.x - (codes.y + codes.z) / 2 }

    struct Profile: CustomStringConvertible {
        /// Median red excess per bin, from the source's edge out.
        let values: [Double]
        /// Mean display codes per bin.
        var colors: [SIMD3<Double>] = []
        var peak: Double { values.prefix(24).max() ?? 0 }
        var peakAt: Double { Double(values.prefix(24).firstIndex(of: peak) ?? 0) * HalationRim.binMillimetres }
        /// Red excess in the first bin outside the edge, as a share of the peak.
        var edgeShare: Double { (values.first ?? 0) / max(peak, 1e-9) }
        /// Where the excess falls under `share` of the peak, beyond it (mm; the bin's start).
        func fall(_ share: Double) -> Double? {
            let start = values.prefix(24).firstIndex(of: peak) ?? 0
            return values[start...].firstIndex { $0 < share * peak }.map { Double($0) * HalationRim.binMillimetres }
        }
        var halfWidth: Double? { fall(0.5) }
        var gone: Double? { fall(0.02) }
        var description: String {
            func mm(_ v: Double?) -> String { v.map { String(format: "%.3f", $0) } ?? "–" }
            let index = values.prefix(24).firstIndex(of: peak) ?? 0
            let shape = String(
                format: "peak %5.1f at %.3f, edge %3.0f%%, half %@, 10%% %@, gone %@", peak, peakAt, 100 * edgeShare, mm(halfWidth),
                mm(fall(0.1)), mm(gone))
            guard index < colors.count else { return shape }
            return shape + String(format: ", rim (%3.0f %3.0f %3.0f)", colors[index].x, colors[index].y, colors[index].z)
        }
    }

    /// The profile around `source` from `excess` (one value per pixel of the frame).
    static func profile(_ excess: [Double], around source: Source, codes: [SIMD3<Double>] = []) -> Profile {
        let mm = millimetresPerPixel
        let reach = Int((source.shape.size / 2 + 2) / mm)
        let bins = Int(1.2 / binMillimetres)
        var groups = [[Double]](repeating: [], count: bins)
        var colors = [SIMD3<Double>](repeating: .zero, count: bins)
        for y in max(Int(source.y) - reach, 0)..<min(Int(source.y) + reach, height) {
            for x in max(Int(source.x) - reach, 0)..<min(Int(source.x) + reach, width) {
                guard let d = source.distance(x, y), d >= 0 else { continue }
                let bin = Int(d / binMillimetres)
                if bin < bins {
                    groups[bin].append(excess[y * width + x])
                    if !codes.isEmpty { colors[bin] += codes[y * width + x] }
                }
            }
        }
        return Profile(
            values: groups.map { $0.isEmpty ? 0 : $0.sorted()[$0.count / 2] },
            colors: codes.isEmpty ? [] : zip(colors, groups).map { $1.isEmpty ? .zero : $0 / Double($1.count) })
    }
}
