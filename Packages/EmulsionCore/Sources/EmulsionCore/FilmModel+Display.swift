import Foundation
import simd

/// Display-referred sources (JPEG, HEIC, Rec.709, Display P3); Swift mirror of the
/// `displayToScene` and `filmSystemRelative` kernels. All values are linear Display P3.
///
/// A finished picture has no scene to recover. Its display values get a scene estimate through
/// the film's own neutral print response, with soft ends where the print can't reach (pure white
/// and black). At render time the print's change under the user's edits is applied to the photo
/// itself, so zero edits reproduce it (before the output gamut fit).
extension FilmModel {
    /// Bisection steps of the Swift reference; the kernel takes 22 (3e-6 stops, below float precision).
    private static let referenceSearchSteps = 60

    /// F_n: display-linear green of the calibrated print of a neutral scene `linear`, at zero edits.
    func neutralPrint(_ linear: Double) -> Double { system(logExposure: layerLogExposure(SIMD3(repeating: linear)), lights: .zero).y }

    /// K, per channel: identity between the knees; above `kneeHigh` display values bend down so
    /// display white lands on F_n(ceiling), below `kneeLow` they bend up so black lands on
    /// F_n(floor). Smooth at the knees, with a closed-form inverse (`expand`).
    struct SoftEnds {
        let kneeHigh, a, kneeLow, b: Double

        init(_ model: FilmModel) {
            let white = model.neutralPrint(0.18 * pow(2, FilmLook.displayCeilingStops))
            let black = model.neutralPrint(0.18 * pow(2, FilmLook.displayFloorStops))
            kneeHigh = FilmLook.displayShoulderKnee
            kneeLow = max(FilmLook.displayToeKnee, FilmLook.displayToeKneeOverBlack * black)
            a = 1 / (white - kneeHigh) - 1 / (1 - kneeHigh)
            b = 1 / (kneeLow - black) - 1 / kneeLow
        }

        func compress(_ y: Double) -> Double {
            if y > kneeHigh { return kneeHigh + (y - kneeHigh) / (1 + a * (y - kneeHigh)) }
            if y < kneeLow { return kneeLow - (kneeLow - y) / (1 + b * (kneeLow - y)) }
            return y
        }

        func expand(_ v: Double) -> Double {
            if v > kneeHigh { return kneeHigh + (v - kneeHigh) / (1 - a * (v - kneeHigh)) }
            if v < kneeLow { return kneeLow - (kneeLow - v) / (1 - b * (kneeLow - v)) }
            return v
        }
    }

    var softEnds: SoftEnds { SoftEnds(self) }

    /// Display-linear P3 → scene estimate: each layer is exposed to the neutral light whose
    /// print matches the soft-ended display value.
    func sceneEstimate(fromDisplay display: SIMD3<Double>) -> SIMD3<Double> {
        let ends = softEnds
        return inverseSensitivity * SIMD3((0..<3).map { layerExposure(fromDisplay: display[$0], ends: ends) })
    }

    /// One layer's exposure for a display-linear value: the neutral light whose print matches
    /// it after the soft ends, found by bisection.
    func layerExposure(fromDisplay value: Double, ends: SoftEnds) -> Double {
        let target = ends.compress(min(1, max(0, value)))
        var lo = FilmLook.displayFloorStops - FilmLook.displaySearchMarginStops
        var hi = FilmLook.displayCeilingStops + FilmLook.displaySearchMarginStops
        for _ in 0..<Self.referenceSearchSteps {
            let mid = (lo + hi) / 2
            if neutralPrint(0.18 * pow(2, mid)) < target { lo = mid } else { hi = mid }
        }
        return 0.18 * pow(2, (lo + hi) / 2)
    }

    /// The inverse of `sceneEstimate`, in closed form. The neutral print is clamped to what the
    /// soft ends produce for display 0…1, so the result stays in 0…1 for any scene (the final clamp
    /// only removes rounding at the ends).
    func display(fromSceneEstimate scene: SIMD3<Double>) -> SIMD3<Double> {
        let ends = softEnds
        let (lo, hi) = (ends.compress(0), ends.compress(1))
        let exposure = simd_max(sensitivity * scene, SIMD3(repeating: Self.layerExposureFloor))
        return SIMD3((0..<3).map { min(1, max(0, ends.expand(min(hi, max(lo, neutralPrint(exposure[$0])))))) })
    }

    /// Display-linear print of a display-referred photo under edits, before gamut mapping.
    /// `estimate` is the photo's scene estimate; `edited` is the scene the edits print (the
    /// estimate with exposure applied: `render` does not apply exposure).
    /// Per channel, the edited print e's ratio to the zero-edit print b is applied to the photo:
    /// out = e·g with g = photo/b. Where the photo is darker than its print (g < 1) a lift is added,
    /// so a zero channel can still rise (desaturation): with d = e − b,
    ///   lift = (1 − g)²·d                  when the edit brightens (d ≥ 0),
    ///   lift = (1 − g)²·t·d·e/b            when it darkens, t = min(1, g/(1 − g)²).
    /// Zero edits reproduce the photo (d = 0). For g ≥ (3 − √5)/2 ≈ 0.382 (t = 1) the slope through
    /// zero edits is g + (1 − g)² both ways; below that the kink shrinks continuously to the one a
    /// zero channel must have (it can rise but not fall below zero). When darkening, out is never
    /// negative and never falls as e rises: it is a convex quadratic in e with slope
    /// g − (1 − g)²·t ≥ 0 at e = 0. Halation (`glow` at the exposure of `edited`, `k`) enters the
    /// edited print only, as in `render`. With a light leak in `edited`, `unleaked` is the
    /// same light without it: `photoShare` of the relative print is kept and the rest is the film's own edited print.
    func renderRelative(
        estimate: SIMD3<Double>, edited: SIMD3<Double>, lights: SIMD3<Double>, saturation: Double, glow: SIMD3<Double> = .zero,
        layerReturn k: SIMD3<Double> = .zero, unleaked: SIMD3<Double>? = nil, rating: SIMD3<Double> = .zero
    ) -> SIMD3<Double> {
        let base = comparable(render(estimate))
        let print = render(edited, lights: lights, saturation: saturation, glow: glow, layerReturn: k, rating: rating)
        let compared = comparable(print)
        let photo = display(fromSceneEstimate: estimate)
        let received = exposeLayers(edited, saturation: saturation, glow: glow, layerReturn: k)
        let relative = timingFadedToWhite(
            SIMD3((0..<3).map { c in Self.relative(print: compared[c], base: base[c], photo: photo[c]) }), light: received.light,
            lights: lights, rating: rating)
        guard let unleaked else { return relative }
        let share = photoShare(
            leaked: received,
            unleaked: exposeLayers(unleaked, saturation: saturation, glow: glow, layerReturn: k))
        return print + (relative - print) * share
    }

    /// The luminance over which `timingFadedToWhite` takes timing out. Artistic: narrow, but wide enough to leave no visible
    /// step (`BandingTests`).
    static let timingFadeLuminance = 0.85...0.98

    /// Display white has no room for a tint, so near it the user's printer timing leaves the photo's print `picture`. Without
    /// this the gamut fit drops the whole tint within a code of white (kernel `timingFadedToWhite`). `light` is what the
    /// layers saw.
    private func timingFadedToWhite(
        _ picture: SIMD3<Double>, light: SIMD3<Double>, lights: SIMD3<Double>, rating: SIMD3<Double>
    ) -> SIMD3<Double> {
        let band = Self.timingFadeLuminance
        let share = Self.smoothstep(band.lowerBound, band.upperBound, dot(picture, Self.p3Luminance))
        guard share > 0, lights != .zero else { return picture }
        let neutral = timedNeutral(max(light.max(), Self.layerExposureFloor), lights: lights, rating: rating)
        return SIMD3((0..<3).map { picture[$0] * pow(neutral.y / neutral[$0], share) })
    }

    /// The least a slide's channel counts as in `renderRelative`, as a share of its brightest. A saturated slide color can
    /// be outside P3, with a channel at or below 0 that no photo can be compared with. Artistic.
    static let slideComparisonShare = 0.05

    /// A picture as `renderRelative` compares it (kernel `comparable`).
    private func comparable(_ picture: SIMD3<Double>) -> SIMD3<Double> {
        slide == nil ? picture : simd_max(picture, SIMD3(repeating: Self.slideComparisonShare * picture.max()))
    }

    /// The share compares layer exposures over this floor, 5 stops under mid-gray, plus `photoShareCrosstalk` of the
    /// photo's brightest layer: a leak too faint to show in the print, or in one layer under a bright one, must not take a
    /// dark channel's offset away at once. Artistic: the smallest values that add no visible step (docs/ENGINE.md).
    static let photoShareFloor = 0.18 / 32
    static let photoShareCrosstalk = 0.25

    /// How much of the photo's own offset from its print stays under a light leak, per channel (kernel `photoShare`):
    /// the part of the layer's exposure that is the photo's, from what the layers receive (`exposeLayers`) with the leak
    /// and without. The offset belongs to the photo, so where the leak exposes the film instead, the film's own print is
    /// right. Where the leak makes retention turn that print to white, no channel keeps it.
    /// Both sides take the leaked light's halation, so the leak's own halo counts as the photo's light.
    func photoShare(
        leaked: (light: SIMD3<Double>, exposure: SIMD3<Double>), unleaked: (light: SIMD3<Double>, exposure: SIMD3<Double>)
    ) -> SIMD3<Double> {
        func white(_ light: SIMD3<Double>) -> Double {
            Self.retentionWhiteShare(stops: log2(max(light.max(), Self.layerExposureFloor) / 0.18))
        }
        let base = SIMD3(repeating: Self.photoShareFloor + Self.photoShareCrosstalk * unleaked.exposure.max())
        return simd_min((unleaked.exposure + base) / (leaked.exposure + base), .one)
            * (1 - max(white(leaked.light) - white(unleaked.light), 0))
    }

    /// One channel of `renderRelative`: the edited print `print`, the zero-edit print `base` and the photo.
    static func relative(print e: Double, base b: Double, photo: Double) -> Double {
        let bb = max(b, 1e-6)
        let g = photo / bb
        guard g < 1 else { return e * g }
        let shortfall = (1 - g) * (1 - g)
        let d = e - bb
        let t = shortfall > g ? g / shortfall : 1
        let lift = d >= 0 ? shortfall * d : shortfall * t * d * e / bb
        return e * g + lift
    }
}
