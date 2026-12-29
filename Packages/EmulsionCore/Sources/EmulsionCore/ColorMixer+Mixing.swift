import CoreImage
import simd

/// The mixer's math, mirrored by the kernel `colorMixer`; the shapes and amounts are artistic (docs/ENGINE.md, "Color mixer").
extension ColorMixer {
    /// How far a band's hue moves toward its neighbor's center at full amount: low enough that opposed neighbors never
    /// swap hues (docs/CONSTANTS.md, "ColorMixer").
    static let hueReach = 0.35
    /// Stops of scene light at full luminance.
    static let luminanceStops = 1.0
    /// OKLab chroma over lightness below which luminance fades out, so grays, whose hue is noise, never move.
    static let neutralChroma = 0.08
    /// A hue curve slope over this many times its smaller neighboring secant could turn back (3 is the Fritsch-Carlson limit).
    private static let steepestSlope = 2.0

    /// What a band does at its center; between centers the values blend smoothly.
    struct BandEffect {
        /// Degrees of OKLab hue added, and the hue curve's slope (output over input hue) there.
        let hueShift, hueSlope: Double
        let saturation, stops: Double

        var vector: CIVector { CIVector(x: hueShift, y: hueSlope, z: saturation, w: stops) }
    }

    /// Degrees from each band's center to the next one's.
    static let bandGaps: [Double] = {
        let centers = Band.allCases.map(\.centerDegrees)
        return centers.indices.map { $0 + 1 < centers.count ? centers[$0 + 1] - centers[$0] : centers[0] + 360 - centers[$0] }
    }()

    /// Per band in order. The slopes make the hue curve a monotone cubic (Fritsch and Carlson, SIAM J. Numer. Anal. 17(2),
    /// 1980): hues keep their order at any setting, so a hue ramp never folds.
    var effects: [BandEffect] {
        let bands = Band.allCases.map { self[$0] }
        let gaps = Self.bandGaps
        let count = bands.count
        let shifts = bands.indices.map { i in
            bands[i].hue * Self.hueReach * (bands[i].hue >= 0 ? gaps[i] : gaps[(i + count - 1) % count])
        }
        let secants = bands.indices.map { i in 1 + (shifts[(i + 1) % count] - shifts[i]) / gaps[i] }
        return bands.indices.map { i in
            BandEffect(
                hueShift: shifts[i], hueSlope: min(1, Self.steepestSlope * min(secants[i], secants[(i + count - 1) % count])),
                saturation: bands[i].saturation, stops: bands[i].luminance * Self.luminanceStops)
        }
    }

    /// The effect at an OKLab hue in degrees; its `hueSlope` is unused.
    static func effect(atHue hue: Double, effects: [BandEffect]) -> BandEffect {
        let first = Band.allCases[0].centerDegrees
        var along = (hue - first).truncatingRemainder(dividingBy: 360)
        if along < 0 { along += 360 }
        var i = 0
        while i + 1 < bandGaps.count, along >= bandGaps[i] {
            along -= bandGaps[i]
            i += 1
        }
        let (a, b, gap) = (effects[i], effects[(i + 1) % effects.count], bandGaps[i])
        let t = along / gap
        let w = FilmModel.smoothstep(0, 1, t)
        func blend(_ value: KeyPath<BandEffect, Double>) -> Double { a[keyPath: value] + (b[keyPath: value] - a[keyPath: value]) * w }
        let bend = gap * t * (1 - t) * ((1 - t) * (a.hueSlope - 1) - t * (b.hueSlope - 1))
        return BandEffect(hueShift: blend(\.hueShift) + bend, hueSlope: 1, saturation: blend(\.saturation), stops: blend(\.stops))
    }

    /// How far a color with P3 offsets `offset` = p/Y − 1 is from gray: 0 gray, about 1 where a channel reaches zero. A
    /// 4-norm of the channels below Y rather than the lowest one, which would leave a crease at the primaries.
    private static func purity(_ offset: SIMD3<Double>) -> Double {
        let below = simd_max(-offset, .zero)
        return (below * below * below * below).sum().squareRoot().squareRoot()
    }

    /// Linear P3 scene light `scene` mixed. The hue turns in OKLab; luminance and purity are kept, then saturation scales
    /// the distance from gray and luminance the light. Scaling the scene scales the result, so the exposure control and
    /// the mixer commute.
    func mixed(_ scene: SIMD3<Double>) -> SIMD3<Double> { Self.mixed(scene, effects: effects) }

    static func mixed(_ scene: SIMD3<Double>, effects: [BandEffect]) -> SIMD3<Double> {
        // Light outside P3 (a deep blue LED's negative channels) has a luminance near or below zero, so its nearest P3
        // color is mixed and the rest carried along.
        let inside = simd_max(scene, .zero)
        let outside = scene - inside
        let luminance = dot(inside, FilmModel.p3Luminance)
        let lab = OKLab.lab(fromSRGB: toSRGB * inside)
        let chroma = simd_length(SIMD2(lab.y, lab.z))
        guard luminance > 0, lab.x > 0, chroma > grayChroma * lab.x else { return scene }
        let effect = effect(atHue: atan2(lab.z, lab.y) * 180 / .pi, effects: effects)
        // Colors the edit doesn't reach stay exactly as they were.
        if effect.hueShift == 0, effect.saturation == 0, effect.stops == 0 { return scene }

        let turn = effect.hueShift * .pi / 180
        let turnedLab = SIMD3(lab.x, lab.y * cos(turn) - lab.z * sin(turn), lab.y * sin(turn) + lab.z * cos(turn))
        let turned = fromSRGB * OKLab.sRGB(fromLab: turnedLab)
        let turnedLuminance = dot(turned, FilmModel.p3Luminance)
        guard turnedLuminance > 0 else { return scene }
        let offset = turned / turnedLuminance - 1
        let purity = purity(inside / luminance - 1)
        // As pure as before the turn, up to the gamut's edge.
        let kept = min(purity / max(Self.purity(offset), 1e-6), 1 / max(-offset.min(), 1e-6))
        // A boost shrinks to nothing at the gamut's edge, so it never pushes a color outside P3.
        let saturation = 1 + effect.saturation * (effect.saturation > 0 ? 1 - min(purity, 1) : 1)
        let gain = exp2(effect.stops * FilmModel.smoothstep(0, neutralChroma, chroma / lab.x))
        return gain * (luminance * (1 + offset * (kept * saturation)) + outside * min(saturation, 1))
    }

    private static let toSRGB = InputColorSpace.linearP3.toWorking
    private static let fromSRGB = toSRGB.inverse
    /// Chroma over lightness of a gray, which is passed through: float rounding leaves less.
    private static let grayChroma = 1e-5
}

extension Kernels {
    /// `scene` (working space) through `mixer` (kernel `colorMixer`). A neutral mixer adds no kernel, so the render is
    /// unchanged.
    func colorMixed(_ scene: CIImage, _ mixer: ColorMixer) throws -> CIImage {
        mixer.isNeutral ? scene : try run(colorMixer, scene.extent, [scene] + mixer.effects.map(\.vector))
    }

    /// Clipped light (`highlightClippedLight`) through `mixer`, its soft-clip share kept, so a lamp's glow has the lamp's
    /// mixed color.
    func colorMixed(clippedLight light: CIImage, _ mixer: ColorMixer) throws -> CIImage {
        mixer.isNeutral ? light : try run(clippedLightMixed, light.extent, [try colorMixed(light, mixer), light])
    }
}
