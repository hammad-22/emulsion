import CoreImage
import Foundation
import simd

/// Synthetic scenes whose true light is known everywhere, including far over the clip, for measuring how well
/// clipped highlights are recovered (MOV-158). Linear working-space light, 0.18 is mid-gray; pixels are
/// row-major, top row first. Levels are stops over mid-gray of the brightest channel.
public enum HighlightTruthScenes {
    public struct Region: Sendable {
        public let name: String
        public let x: Range<Int>
        public let y: Range<Int>

        public func contains(x: Int, y: Int) -> Bool { self.x.contains(x) && self.y.contains(y) }
    }

    public struct Scene: Sendable {
        public let name: String
        public let width: Int
        public let height: Int
        public let truth: [SIMD3<Float>]
        public let regions: [Region]
        /// The true light the dark frames see when it differs from the main frame's (lights that moved); nil when equal.
        public var darkFrameTruth: [SIMD3<Float>]? = nil

        /// The true light of the dark frames.
        public var darkTruth: [SIMD3<Float>] { darkFrameTruth ?? truth }

        /// The truth as a linear sRGB image (Core Image's bottom-left origin).
        public var image: CIImage {
            Fixtures.image(width: width, height: height, space: Fixtures.linearSRGB) { x, y in truth[(height - 1 - y) * width + x] }
        }

        /// The same scene `factor` times larger on each side (each pixel repeated), regions scaled with it.
        public func upsampled(by factor: Int) -> Scene {
            let (wide, high) = (width * factor, height * factor)
            func upsampled(_ light: [SIMD3<Float>]) -> [SIMD3<Float>] {
                (0..<wide * high).map { i in light[(i / wide / factor) * width + i % wide / factor] }
            }
            let scaled = regions.map { r in
                Region(
                    name: r.name, x: r.x.lowerBound * factor..<r.x.upperBound * factor,
                    y: r.y.lowerBound * factor..<r.y.upperBound * factor)
            }
            return Scene(
                name: "\(name)×\(factor)", width: wide, height: high, truth: upsampled(truth), regions: scaled,
                darkFrameTruth: darkFrameTruth.map(upsampled))
        }
    }

    public static let midGray = 0.18
    /// The main frame clips 3.5 stops over mid-gray, as a phone exposing for mid-gray does.
    public static let clipStops = 3.5
    public static var clipLevel: Double { level(clipStops) }
    public static let width = 512
    public static let height = 384

    private static let neutral = SIMD3<Double>(1, 1, 1)
    /// Tungsten-like lamp color (artistic).
    private static let warm = SIMD3<Double>(1, 0.6, 0.25)
    /// Red rear lamp color (artistic).
    private static let tailLight = SIMD3<Double>(1, 0.08, 0.05)
    /// Brightness of the night ground, stops over mid-gray, left to right.
    private static let nightGroundStops = (-4.0)...(-2.0)

    public static func all() -> [Scene] {
        [nightLamps(), nightLantern(), daylightSmallBulbs(), clippedSky(), whiteSurface(), specularGlints()]
    }

    /// Three bare lamps (+9, +10, +8 stops; the largest warm) and a +9 tube on dark ground.
    public static func nightLamps(radii: (Int, Int, Int) = (3, 8, 20)) -> Scene {
        var canvas = Canvas(ground: nightGround)
        let regions = paintLamps(&canvas, radii: radii)
        return canvas.scene("nightLamps", regions: regions)
    }

    @discardableResult
    private static func paintLamps(_ canvas: inout Canvas, radii: (Int, Int, Int) = (3, 8, 20)) -> [Region] {
        let lamps = [(radii.0, 9.0, neutral, 110, 110), (radii.1, 10.0, neutral, 260, 130), (radii.2, 8.0, warm, 400, 170)]
        var regions = [Region]()
        for (radius, stops, color, cx, cy) in lamps {
            regions.append(
                canvas.disc(center: (cx, cy), radius: radius, light: color * level(stops), name: "lamp r\(radius) +\(Int(stops))"))
        }
        regions.append(canvas.rectangle(x: 60..<64, y: 200..<320, light: neutral * level(9), name: "tube 4x120 +9"))
        return regions
    }

    /// Two touching bare lamps (r 4) four stops apart, +6 and +10, on dark ground: a preview pixel holds both.
    public static func adjacentLamps() -> Scene {
        var canvas = Canvas(ground: nightGround)
        let dim = canvas.disc(center: (252, 192), radius: 4, light: neutral * level(6), name: "lamp r4 +6")
        let bright = canvas.disc(center: (261, 192), radius: 4, light: neutral * level(10), name: "lamp r4 +10")
        return canvas.scene("adjacentLamps", regions: [dim, bright])
    }

    /// Two lamps whose bulbs no 10-stop frame holds (12 stops over the clip), in warm glass 3 stops over it: a globe
    /// wider than halation's reach (0.5 mm on the film) around its bulb, and a compact lamp; and a window 2 stops over the
    /// clip. On dark ground.
    public static func nightSaturatedLamps() -> Scene {
        var canvas = Canvas(ground: nightGround)
        let globe = canvas.disc(center: (130, 180), radius: 20, light: warm * level(clipStops + 3), name: "globe r20 +6.5")
        canvas.disc(center: (130, 180), radius: 3, light: warm * level(clipStops + 12), name: "")
        let lamp = canvas.disc(center: (250, 180), radius: 4, light: warm * level(clipStops + 3), name: "lamp r4 +6.5")
        canvas.disc(center: (250, 180), radius: 1, light: warm * level(clipStops + 12), name: "")
        let window = canvas.rectangle(x: 360..<420, y: 130..<220, light: warm * level(clipStops + 2), name: "window 60x90 +5.5")
        return canvas.scene("nightSaturatedLamps", regions: [lamp, globe, window])
    }

    /// A shaded lantern at +5.5 stops on dark ground.
    public static func nightLantern(radius: Int = 14) -> Scene {
        var canvas = Canvas(ground: nightGround)
        let region = canvas.disc(center: (256, 192), radius: radius, light: SIMD3(1, 0.75, 0.45) * level(5.5), name: "lantern +5.5")
        return canvas.scene("nightLantern", regions: [region])
    }

    /// Daylight with six small bulbs (+4.5 stops, about one over the clip) under an awning, and a crosswalk just
    /// under the clipped weight's start (0.8 of the clip), which must stay unmeasured.
    public static func daylightSmallBulbs(bulbRadii: [Int] = [2, 3, 2, 3, 2, 3]) -> Scene {
        let awning = 150..<200
        var canvas = Canvas { x, y in
            awning.contains(y) ? SIMD3(repeating: 0.05) : SIMD3(1, 0.97, 0.92) * (0.18 + 0.42 * Double(x) / Double(width - 1))
        }
        for (i, radius) in bulbRadii.enumerated() {
            canvas.disc(center: (60 + 78 * i, 175), radius: radius, light: warm * level(4.5), name: "")
        }
        let bulbs = Region(name: "bulbs r2-3 +4.5", x: 50..<470, y: 168..<183)
        let stripeWidth = 24
        let crosswalk = Region(name: "crosswalk 0.8 clip", x: 100..<412, y: 280..<340)
        for x in crosswalk.x where (x - crosswalk.x.lowerBound) / stripeWidth % 2 == 0 {
            canvas.rectangle(x: x..<x + 1, y: crosswalk.y, light: neutral * 0.8 * clipLevel, name: "")
        }
        return canvas.scene("daylightSmallBulbs", regions: [bulbs, crosswalk])
    }

    /// The top third is sky from +5 stops at the top to +3 at its bottom edge, clipping broadly.
    public static func clippedSky() -> Scene {
        let skyHeight = height / 3
        let canvas = Canvas { x, y in
            guard y < skyHeight else { return SIMD3(0.9, 0.85, 0.8) * (0.05 + 0.3 * Double(x) / Double(width - 1)) }
            return SIMD3(0.85, 0.95, 1) * level(5 - 2 * Double(y) / Double(skyHeight - 1))
        }
        return canvas.scene("clippedSky", regions: [Region(name: "sky +3..+5", x: 0..<width, y: 0..<skyHeight)])
    }

    /// A large white wall at +3.2 stops, under the clip; nothing clips.
    public static func whiteSurface() -> Scene {
        var canvas = Canvas { _, _ in SIMD3(repeating: 0.1) }
        let wall = canvas.rectangle(x: 100..<412, y: 80..<300, light: SIMD3(1, 0.97, 0.92) * level(3.2), name: "wall +3.2")
        return canvas.scene("whiteSurface", regions: [wall])
    }

    /// A sunlit surface at +2.5 stops with twenty 1–2 px glints at +7.
    public static func specularGlints(count: Int = 20) -> Scene {
        var canvas = Canvas { _, _ in SIMD3(1, 0.95, 0.88) * level(2.5) }
        for i in 0..<count {
            let (x, y, size) = (40 + i * 97 % 430, 40 + i * 61 % 300, 1 + i % 2)
            canvas.rectangle(x: x..<x + size, y: y..<y + size, light: neutral * level(7), name: "")
        }
        return canvas.scene("specularGlints", regions: [Region(name: "glints 1-2px +7 (all)", x: 0..<width, y: 0..<height)])
    }

    /// A dark roofline and a pole against sky near the sun: the sky is +6 stops over mid-gray at the left of the roofline
    /// rising to +8 at the right (2.5–4.5 over the clip), brightening upward by 0.5 stop; the building and pole are 3
    /// stops under mid-gray. Film rims such an edge on the dark side.
    public static func backlitEdge() -> Scene {
        let (roof, pole) = (230, 300..<306)
        let canvas = Canvas { x, y in
            if y >= roof || (pole.contains(x) && y >= 90) { return SIMD3(0.95, 0.9, 0.85) * level(-3) }
            let stops = 6 + 2 * Double(x) / Double(width - 1) + 0.5 * Double(roof - y) / Double(roof)
            return SIMD3(0.9, 0.97, 1) * level(stops)
        }
        return canvas.scene(
            "backlitEdge",
            regions: [
                Region(name: "roofline +6..+8", x: 0..<width, y: roof - 24..<roof + 24),
                Region(name: "pole +7.2 sky", x: pole.lowerBound - 24..<pole.upperBound + 24, y: 90..<roof - 24),
            ])
    }

    /// A room from −1 stop (left) to +1 (right) with two windows at +5 and +6 stops (1.5 and 2.5 over the clip) and two
    /// small warm wall lamps (r 3) at +6.
    public static func sunlitInterior() -> Scene {
        var canvas = Canvas { x, _ in SIMD3(1, 0.95, 0.88) * level(-1 + 2 * Double(x) / Double(width - 1)) }
        let windows = [
            canvas.rectangle(x: 70..<150, y: 90..<230, light: SIMD3(0.92, 0.97, 1) * level(5), name: "window +5"),
            canvas.rectangle(x: 330..<410, y: 90..<230, light: SIMD3(0.92, 0.97, 1) * level(6), name: "window +6"),
        ]
        canvas.disc(center: (220, 150), radius: 3, light: warm * level(6), name: "")
        canvas.disc(center: (270, 150), radius: 3, light: warm * level(6), name: "")
        let lamps = Region(name: "wall lamps r3 +6", x: 212..<279, y: 142..<159)
        return canvas.scene("sunlitInterior", regions: windows + [lamps])
    }

    /// nightLamps' lamps and tube with traffic that moves between the main and the dark frames: a headlight pair (r 5,
    /// +9) moved 12 px, another moved 60 px (past the local search's window), a red tail-light pair (r 3, +7) moved
    /// 25 px, a +9 light in the main frame only (it left the frame), and headlight pairs 2 stops brighter (+11) and 2
    /// stops dimmer (+7) than the fixed lamps, both moved 60 px.
    public static func nightTraffic() -> Scene {
        var main = Canvas(ground: nightGround)
        var dark = Canvas(ground: nightGround)
        var regions = paintLamps(&main)
        paintLamps(&dark)
        let movers: [(name: String, xs: [Int], y: Int, radius: Int, light: SIMD3<Double>, move: Int)] = [
            ("headlights r5 +9 moved 12px", [150, 190], 300, 5, neutral * level(9), 12),
            ("headlights r5 +9 moved 60px", [230, 350], 250, 5, neutral * level(9), 60),
            ("tail lights r3 +7 moved 25px", [300, 360], 345, 3, tailLight * level(7), 25),
            ("headlights r5 +11 moved 60px", [150, 270], 40, 5, neutral * level(11), 60),
            ("headlights r5 +7 moved 60px", [250, 370], 290, 5, neutral * level(7), 60),
        ]
        for mover in movers {
            var parts = [Region]()
            for x in mover.xs {
                parts.append(main.disc(center: (x, mover.y), radius: mover.radius, light: mover.light, name: mover.name))
                dark.disc(center: (x + mover.move, mover.y), radius: mover.radius, light: mover.light, name: "")
            }
            regions.append(
                Region(name: mover.name, x: parts[0].x.lowerBound..<parts[parts.count - 1].x.upperBound, y: parts[0].y))
        }
        regions.append(main.disc(center: (490, 60), radius: 5, light: neutral * level(9), name: "vanished r5 +9"))
        var scene = main.scene("nightTraffic", regions: regions)
        scene.darkFrameTruth = dark.scene("", regions: []).truth
        return scene
    }

    /// daylightSmallBulbs under clippedSky's sky, with the dark frames' light shifted half a cell (`darkFrameShift`
    /// pixels, bilinear) to the right: frames that disagree slightly.
    public static func daylightDisagreement(darkFrameShift: Double = 0.5) -> Scene {
        let bulbs = daylightSmallBulbs()
        let sky = clippedSky()
        let skyHeight = height / 3
        let pixels = (0..<width * height).map { i in i / width < skyHeight ? sky.truth[i] : bulbs.truth[i] }
        var scene = Scene(name: "daylightDisagreement", width: width, height: height, truth: pixels, regions: bulbs.regions + sky.regions)
        scene.darkFrameTruth = (0..<width * height).map { i in
            let (x, y) = (i % width, i / width)
            let source = Double(x) - darkFrameShift
            let left = min(max(Int(floor(source)), 0), width - 1)
            let right = min(left + 1, width - 1)
            let t = Float(source - floor(source))
            return pixels[y * width + left] * (1 - t) + pixels[y * width + right] * t
        }
        return scene
    }

    /// Cool lamp color, a daylight-blue panel (artistic).
    private static let cool = SIMD3<Double>(0.55, 0.75, 1)

    /// A chart of 24 patches (40 px: saturated and pale colours and a gray scale, at most 0.16 of the clip, so 3200 K's
    /// blue gain leaves them unclipped) on mid-gray, with five clipped lamps (r 6–14): neutral +9, warm +8, cool +8, a
    /// red tail light +7 and a green sign +7. Enough colour to fit a white-balance transform freely (MOV-158).
    public static func colorChartLamps() -> Scene {
        var canvas = Canvas { _, _ in SIMD3(repeating: midGray) }
        let patches: [SIMD3<Double>] = [
            [0.8, 0.1, 0.1], [0.1, 0.7, 0.15], [0.1, 0.15, 0.8], [0.8, 0.75, 0.1], [0.7, 0.1, 0.7], [0.1, 0.7, 0.75],
            [0.9, 0.45, 0.1], [0.35, 0.15, 0.7], [0.55, 0.8, 0.2], [0.85, 0.35, 0.45], [0.2, 0.4, 0.65], [0.4, 0.3, 0.2],
            [0.95, 0.8, 0.7], [0.7, 0.85, 0.95], [0.8, 0.95, 0.75], [0.95, 0.75, 0.85], [0.6, 0.55, 0.4], [0.3, 0.5, 0.35],
            [0.95, 0.95, 0.95], [0.6, 0.6, 0.6], [0.36, 0.36, 0.36], [0.19, 0.19, 0.19], [0.09, 0.09, 0.09], [0.035, 0.035, 0.035],
        ]
        for (i, color) in patches.enumerated() {
            let (column, row) = (i % 6, i / 6)
            let x = 24 + column * 48
            let y = 24 + row * 48
            canvas.rectangle(x: x..<x + 40, y: y..<y + 40, light: color * 0.35, name: "")
        }
        // Sizes and places all differ, so the dark frames register on them unambiguously.
        let lamps: [(String, SIMD3<Double>, Double, Int, Int, Int)] = [
            ("neutral", neutral, 9, 350, 50, 12), ("warm", warm, 8, 455, 85, 8), ("cool", cool, 8, 378, 172, 10),
            ("red", tailLight, 7, 470, 215, 6), ("green", SIMD3(0.1, 1, 0.3), 7, 405, 310, 14),
        ]
        let regions = lamps.map { name, color, stops, cx, cy, radius in
            canvas.disc(center: (cx, cy), radius: radius, light: color * level(stops), name: "lamp \(name) r\(radius) +\(Int(stops))")
        }
        return canvas.scene("colorChartLamps", regions: regions)
    }

    /// Two lamps with a soft (Gaussian) fall-off into night ground, neutral (σ 5 px, +9 at the centre) and warm (σ 7 px,
    /// +8.5), beside nightLamps' hard lamps and tube (which the dark frames register on): the soft lamps cross the clip
    /// 14–16 px out, through partly clipped, coloured edges (MOV-158).
    public static func softLamps() -> Scene {
        let lamps: [(name: String, color: SIMD3<Double>, stops: Double, sigma: Double, x: Int, y: Int)] = [
            ("soft neutral σ5 +9", neutral, 9, 5, 190, 300), ("soft warm σ7 +8.5", warm, 8.5, 7, 400, 310),
        ]
        var canvas = Canvas { x, y in
            var light = nightGround(x: x, y: y)
            for lamp in lamps {
                let r2 = Double((x - lamp.x) * (x - lamp.x) + (y - lamp.y) * (y - lamp.y))
                light += lamp.color * level(lamp.stops) * exp(-r2 / (2 * lamp.sigma * lamp.sigma))
            }
            return light
        }
        paintLamps(&canvas)
        let regions = lamps.map { lamp in
            let reach = Int(4 * lamp.sigma)
            return Region(name: lamp.name, x: lamp.x - reach..<lamp.x + reach + 1, y: lamp.y - reach..<lamp.y + reach + 1)
        }
        return canvas.scene("softLamps", regions: regions)
    }

    public static func level(_ stopsOverMidGray: Double) -> Double { midGray * exp2(stopsOverMidGray) }

    private static func nightGround(x: Int, y: Int) -> SIMD3<Double> {
        let t = Double(x) / Double(width - 1)
        let tint = SIMD3(0.9, 1, 1.15) + SIMD3(0.1, 0, -0.15) * Double(y) / Double(height - 1)
        return tint * level(nightGroundStops.lowerBound + (nightGroundStops.upperBound - nightGroundStops.lowerBound) * t)
    }

    /// Paints shapes over a ground; each shape returns its region with a margin of `regionMargin` pixels.
    private struct Canvas {
        private static let regionMargin = 3
        private var pixels: [SIMD3<Double>]

        init(ground: (Int, Int) -> SIMD3<Double>) {
            pixels = (0..<width * height).map { ground($0 % width, $0 / width) }
        }

        @discardableResult
        mutating func disc(center: (x: Int, y: Int), radius: Int, light: SIMD3<Double>, name: String) -> Region {
            let x = center.x - radius..<center.x + radius + 1
            let y = center.y - radius..<center.y + radius + 1
            for py in y {
                for px in x where (px - center.x) * (px - center.x) + (py - center.y) * (py - center.y) <= radius * radius {
                    pixels[py * width + px] = light
                }
            }
            return Self.region(name, x: x, y: y)
        }

        @discardableResult
        mutating func rectangle(x: Range<Int>, y: Range<Int>, light: SIMD3<Double>, name: String) -> Region {
            for py in y { for px in x { pixels[py * width + px] = light } }
            return Self.region(name, x: x, y: y)
        }

        func scene(_ name: String, regions: [Region]) -> Scene {
            Scene(name: name, width: width, height: height, truth: pixels.map { SIMD3<Float>($0) }, regions: regions)
        }

        private static func region(_ name: String, x: Range<Int>, y: Range<Int>) -> Region {
            Region(
                name: name, x: max(0, x.lowerBound - regionMargin)..<min(width, x.upperBound + regionMargin),
                y: max(0, y.lowerBound - regionMargin)..<min(height, y.upperBound + regionMargin))
        }
    }
}
