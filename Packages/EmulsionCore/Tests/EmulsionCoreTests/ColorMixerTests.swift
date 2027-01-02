import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The color mixer (MOV-67): the kernel matches its Swift mirror, grays never move, hue ramps stay in order without
/// breaks at any setting, and a neutral mixer leaves the render as it was.
struct ColorMixerTests {
    // MARK: Settings

    private static func mixer(_ change: (inout ColorMixer) -> Void) -> ColorMixer {
        var mixer = ColorMixer()
        change(&mixer)
        return mixer
    }

    /// Every band's `path` set by its index.
    private static func mixer(
        _ path: WritableKeyPath<ColorMixer.BandSettings, Double>, _ value: (Int) -> Double
    ) -> ColorMixer {
        mixer { m in for (i, band) in ColorMixer.Band.allCases.enumerated() { m[band][keyPath: path] = value(i) } }
    }

    private static func alternating(_ i: Int) -> Double { i.isMultiple(of: 2) ? 1 : -1 }

    struct Setting: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let mixer: ColorMixer
    }

    static let settings: [Setting] = [
        Setting(testDescription: "bluer sky", mixer: mixer { $0[.blue] = .init(hue: -0.4, saturation: 0.6, luminance: -0.7) }),
        Setting(testDescription: "one hue at its end", mixer: mixer { $0[.green].hue = 1 }),
        Setting(testDescription: "opposed hues", mixer: mixer(\.hue, alternating)),
        Setting(testDescription: "opposed hues, reversed", mixer: mixer(\.hue) { -alternating($0) }),
        Setting(testDescription: "all saturated", mixer: mixer(\.saturation) { _ in 1 }),
        Setting(testDescription: "opposed luminance", mixer: mixer(\.luminance, alternating)),
        Setting(
            testDescription: "mixed",
            mixer: mixer { m in
                for (i, band) in ColorMixer.Band.allCases.enumerated() {
                    m[band] = .init(hue: 0.7 * alternating(i), saturation: 0.3 * Double(i % 3) - 0.3, luminance: 0.5 * alternating(i + 1))
                }
            }),
    ]

    // MARK: Colors

    /// Linear P3 on a grid over the gamut, black left out, at three exposures.
    private static let gamut: [SIMD3<Double>] = [0.02, 1, 16].flatMap { (exposure: Double) -> [SIMD3<Double>] in
        (1..<343).map { (i: Int) -> SIMD3<Double> in
            let grid = SIMD3<Double>(Double(i / 49), Double((i / 7) % 7), Double(i % 7))
            return grid * (exposure / 6)
        }
    }

    private static let p3FromWorking = InputColorSpace.linearP3.toWorking.inverse

    /// Linear P3 around the hue circle in OKLab, `perDegree` samples a degree, at lightness 0.6.
    private static func hueRing(chroma: Double, perDegree: Int = 4) -> [SIMD3<Double>] {
        return (0..<360 * perDegree).map { (i: Int) -> SIMD3<Double> in
            let hue: Double = Double(i) / Double(perDegree) * .pi / 180
            let lab = SIMD3<Double>(1, chroma * cos(hue), chroma * sin(hue)) * 0.6
            return p3FromWorking * OKLab.sRGB(fromLab: lab)
        }
    }

    /// `b`'s hue minus `a`'s, −180…180 degrees.
    private static func turn(from a: SIMD3<Double>, to b: SIMD3<Double>) -> Double {
        (Fixtures.hue(b) - Fixtures.hue(a) + 540).truncatingRemainder(dividingBy: 360) - 180
    }

    // MARK: The mixer

    @Test func okLabMatchesTheFixturesAndInverts() {
        for color in Self.gamut {
            let lab = OKLab.lab(fromSRGB: color)
            #expect(simd_reduce_max(simd_abs(lab - Fixtures.toOKLab(color))) < 1e-9)
            #expect(simd_reduce_max(simd_abs(OKLab.sRGB(fromLab: lab) - color)) < 1e-5 * color.max())
        }
    }

    @Test(arguments: settings)
    func kernelMatchesItsMirror(_ setting: Setting) throws {
        let colors = Self.gamut + [SIMD3(-0.1, 0.05, 1), SIMD3(-0.1, -0.2, 1), SIMD3(1, -0.05, 0.1)]
        let image = Fixtures.row(colors.map { SIMD3<Float>($0) }, space: SceneFixtures.linearP3)
        let mixed = Fixtures.encodedFloats(try EmulsionTestCase.kernels.colorMixed(image, setting.mixer), space: SceneFixtures.linearP3)
        for (measured, color) in zip(mixed, colors) {
            let expected = setting.mixer.mixed(color)
            #expect(simd_reduce_max(simd_abs(measured - expected)) < 2e-3 * expected.max(), "\(color): \(measured) vs \(expected)")
        }
    }

    /// Acceptance: gray is unaffected, at every exposure, in the mirror and in the kernel.
    @Test(arguments: settings)
    func graysNeverMove(_ setting: Setting) throws {
        let grays = (0...40).map { SIMD3(repeating: pow(2, Double($0) / 2 - 12)) }
        for gray in grays { #expect(simd_reduce_max(simd_abs(setting.mixer.mixed(gray) / gray - 1)) < 1e-5) }
        let image = Fixtures.row(grays.map { SIMD3<Float>($0) }, space: SceneFixtures.linear)
        let source = Fixtures.linear(image)
        let mixed = Fixtures.linear(try EmulsionTestCase.kernels.colorMixed(image, setting.mixer))
        for (a, b) in zip(mixed, source) { #expect(simd_reduce_max(simd_abs(a / b - 1)) < 1e-3, "\(a) vs \(b)") }
    }

    /// Acceptance: no breakups on hue ramps. Hues keep their order, and halving the sample spacing halves the largest
    /// step, which a jump would not.
    @Test(arguments: settings, [0.06, 0.15, 0.2])
    func hueRampsStaySmoothAndInOrder(_ setting: Setting, _ chroma: Double) {
        let effects = setting.mixer.effects
        func largestStep(perDegree: Int) -> Double {
            let ring = Self.hueRing(chroma: chroma, perDegree: perDegree)
            let labs = ring.map { EmulsionTestCase.p3ToLab(ColorMixer.mixed($0, effects: effects)) }
            var (largest, slowest) = (0.0, 360.0)
            for (lab, next) in zip(labs, labs.dropFirst() + labs.prefix(1)) {
                slowest = min(slowest, Self.turn(from: lab, to: next))
                largest = max(largest, simd_distance(lab, next))
            }
            #expect(slowest > 0, "\(slowest)° at \(perDegree) samples a degree")
            return largest
        }
        let ratio = largestStep(perDegree: 8) / largestStep(perDegree: 4)
        #expect(ratio < 0.55, "\(ratio)")
    }

    /// Every setting with each hue at an end, up to the strongest chroma a whole hue ring holds inside P3.
    @Test func huesKeepTheirOrderAtEveryExtreme() {
        for chroma in [0.06, 0.15, 0.2] {
            let ring = Self.hueRing(chroma: chroma, perDegree: 1)
            for setting in 0..<(1 << ColorMixer.Band.allCases.count) {
                let effects = Self.mixer(\.hue) { setting >> $0 & 1 == 1 ? 1 : -1 }.effects
                let labs = ring.map { EmulsionTestCase.p3ToLab(ColorMixer.mixed($0, effects: effects)) }
                let slowest = labs.indices.map { Self.turn(from: labs[$0], to: labs[($0 + 1) % labs.count]) }.min() ?? 0
                #expect(slowest > 0, "setting \(setting), chroma \(chroma): \(slowest)")
            }
        }
    }

    /// At a band's center only its own sliders act, so the orange sliders alone decide skin's color.
    @Test(arguments: ColorMixer.Band.allCases)
    func aBandOwnsItsCenter(_ band: ColorMixer.Band) {
        var others = Self.mixer(\.hue, Self.alternating)
        for other in ColorMixer.Band.allCases { (others[other].saturation, others[other].luminance) = (-1, 1) }
        others[band] = .init()
        let effect = ColorMixer.effect(atHue: band.centerDegrees, effects: others.effects)
        #expect(abs(effect.hueShift) < 1e-9 && abs(effect.saturation) < 1e-9 && abs(effect.stops) < 1e-9)
    }

    /// Pinned: the ColorChecker's published light and dark skin (sRGB 194, 150, 130 and 115, 82, 68) are on the orange band.
    @Test(arguments: [SIMD3(194.0, 150, 130), SIMD3(115, 82, 68)])
    func skinIsOnTheOrangeBand(_ code: SIMD3<Double>) {
        let signal = code / 255
        let decode = { ColorMath.decode($0, curve: .sRGB) }
        let hue = Fixtures.hue(Fixtures.toOKLab(SIMD3(decode(signal.x), decode(signal.y), decode(signal.z))))
        let orange = Self.mixer { $0[.orange].saturation = 1 }
        #expect(ColorMixer.effect(atHue: hue, effects: orange.effects).saturation > 0.8, "\(hue)°")
    }

    @Test func theSlidersDoWhatTheySay() {
        let center: Double = ColorMixer.Band.green.centerDegrees * .pi / 180
        let green = SIMD3<Double>(0.6, 0.06 * cos(center), 0.06 * sin(center))
        let color = Self.p3FromWorking * OKLab.sRGB(fromLab: green)
        let before = EmulsionTestCase.p3ToLab(color)
        func after(_ settings: ColorMixer.BandSettings) -> SIMD3<Double> {
            EmulsionTestCase.p3ToLab(Self.mixer { $0[.green] = settings }.mixed(color))
        }
        #expect(Self.turn(from: before, to: after(.init(hue: 1))) > 15, "toward aqua")
        #expect(Self.turn(from: before, to: after(.init(hue: -1))) < -10, "toward yellow")
        #expect(Fixtures.chroma(after(.init(saturation: 1))) > 1.4 * Fixtures.chroma(before))
        #expect(Fixtures.chroma(after(.init(saturation: -1))) < 1e-6)
        for amount in [-1.0, 1] {
            let light = Self.mixer { $0[.green].luminance = amount }.mixed(color)
            #expect(abs(log2(light.y / color.y) - amount * ColorMixer.luminanceStops) < 1e-6)
        }
        let blue = Self.p3FromWorking * OKLab.sRGB(fromLab: SIMD3(0.6, -0.02, -0.08))
        #expect(Self.mixer { $0[.green] = .init(hue: 1, saturation: 1, luminance: 1) }.mixed(blue) == blue)
    }

    /// Hue and saturation keep the scene's P3 luminance, and full saturation leaves the gamut's colors inside it.
    @Test func hueAndSaturationKeepLuminanceAndTheGamut() {
        let saturated = Self.mixer(\.saturation) { _ in 1 }
        let turned = Self.mixer(\.hue) { _ in 1 }
        let turnedBack = Self.mixer(\.hue) { _ in -1 }
        let both = Self.mixer { m in for band in ColorMixer.Band.allCases { m[band] = .init(hue: 1, saturation: 1) } }
        for color in Self.gamut {
            for mixer in [saturated, turned, turnedBack, both] {
                let mixed = mixer.mixed(color)
                #expect(abs(dot(mixed, FilmModel.p3Luminance) / dot(color, FilmModel.p3Luminance) - 1) < 1e-6)
                #expect(mixed.min() > -1e-5 * color.max(), "\(color): \(mixed)")
            }
        }
    }

    /// Scene space: mixing then exposing is exposing then mixing.
    @Test func commutesWithExposure() {
        let mixer = Self.settings.last!.mixer
        for color in Self.gamut {
            let a = mixer.mixed(color * 8)
            #expect(simd_distance(a, mixer.mixed(color) * 8) < 1e-9 * max(1, a.max()))
        }
    }

    /// Deep blue light outside P3, whose P3 luminance crosses zero, mixes without a break (review of MOV-67): no step is
    /// far over the ramp's own.
    @Test(arguments: settings)
    func lightOutsideP3MixesWithoutABreak(_ setting: Setting) {
        let effects = setting.mixer.effects
        let steps = 4000
        let ramp = (0...steps).map { SIMD3(-0.1, 0.1 - 0.4 * Double($0) / Double(steps), 1) }
        #expect(dot(ramp[0], FilmModel.p3Luminance) > 0 && dot(ramp[steps], FilmModel.p3Luminance) < 0)
        let mixed = ramp.map { ColorMixer.mixed($0, effects: effects) }
        let largest = zip(mixed, mixed.dropFirst()).map { simd_distance($0, $1) }.max() ?? 0
        #expect(largest < 0.005, "\(largest)")
    }

    /// Light with nothing inside P3 passes through.
    @Test func blackAndNegativeLightPassThrough() {
        let mixer = Self.settings.last!.mixer
        for color in [SIMD3<Double>.zero, SIMD3(-0.01, -0.01, -0.02)] { #expect(mixer.mixed(color) == color) }
    }

    // MARK: Renders

    private static func bytes(_ adjustments: Adjustments, _ contract: InputContract = .sceneReferred) throws -> Data {
        let scene = SceneFixtures.gradientScene()
        let negative =
            contract == .displayReferred
            ? try EmulsionTestCase.sharedRenderer.developer.sceneFromDisplay(scene) : Negative(image: scene, contract: contract)
        return try NightSceneRenders.bytes(negative, adjustments)
    }

    /// A neutral mixer adds nothing to the render graph, so the image is the very one the scene was developed to.
    @Test func aNeutralMixerIsNotRendered() throws {
        let scene = SceneFixtures.gradientScene()
        var reset = Adjustments()
        reset.colorMixer[.blue].hue = 0.5
        reset.colorMixer[.blue].hue = 0
        #expect(reset.colorMixer.isNeutral && reset == Adjustments())
        #expect(try EmulsionTestCase.kernels.colorMixed(scene, reset.colorMixer) === scene)
        #expect(try Self.bytes(reset) == Self.bytes(Adjustments()))
    }

    /// The mixer reaches both processes and finished pictures.
    @Test func everyProcessAndContractUsesTheMixer() throws {
        for process in RenderProcess.allCases {
            var plain = Adjustments.neutral
            plain.process = process
            var mixed = plain
            mixed.colorMixer = Self.mixer(\.luminance) { _ in -1 }
            for contract in [InputContract.sceneReferred, .displayReferred] {
                #expect(try Self.bytes(mixed, contract) != Self.bytes(plain, contract), "\(process) \(contract)")
            }
        }
    }

    /// A photo's light leak compares the leaked light with the mixed light, not the photo's: with next to no leak, a brighter
    /// band prints as it does without one.
    @Test func aPhotosLeakStartsFromTheMixedLight() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let photo = try renderer.materialize(try renderer.developer.sceneFromDisplay(DisplayFixtures.proofChart()))
        var mixed = Adjustments.neutral
        for band in ColorMixer.Band.allCases { mixed.colorMixer[band].luminance = 1 }
        var leaked = mixed
        leaked.lightLeak = 1e-4
        let plain = EmulsionTestCase.codes(try renderer.render(photo, .neutral))
        let without = EmulsionTestCase.codes(try renderer.render(photo, mixed))
        let with = EmulsionTestCase.codes(try renderer.render(photo, leaked))
        #expect(zip(plain, without).map { simd_reduce_max(simd_abs($0 - $1)) }.max() ?? 0 > 20, "the mixer shows")
        #expect(zip(without, with).map { simd_reduce_max(simd_abs($0 - $1)) }.max() ?? 255 < 1)
    }

    /// Lamps developed orange, like a neon sign that clips one channel, and their measured map (with lower bounds).
    private static func orangeLamps() -> (negative: Negative, map: HighlightEnergyMap) {
        let scene = HighlightTruthScenes.nightLamps()
        let capture = scene.capture(darkFrames: [5], addsNoise: false)
        let main = capture.main.map { $0 * SIMD3(1, 0.5, 0.2) }
        let image = MeasuredHalationTests.image(main, width: scene.width, height: scene.height, space: Fixtures.linearSRGB)
        return (Negative(image: image, contract: .sceneReferred, clipLevel: HighlightTruthScenes.clipLevel), capture.map)
    }

    /// A clipped lamp's glow takes the lamp's mixed color: the source is the mixed scene's layer exposure times the same
    /// boost as unmixed, with the estimate and with a measured map's true light and lower bounds.
    @Test(arguments: [false, true])
    func aClippedLampsGlowFollowsTheMixer(_ measuredMap: Bool) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let (plain, map) = Self.orangeLamps()
        let negative = measuredMap ? plain.withHighlightEnergy(map) : plain
        /// Per pixel, the glow source and the layer exposure of the developed scene.
        func sources(_ mixer: ColorMixer) throws -> (glow: [Float], exposure: [Float]) {
            var a = CuratedLooks.nightGlow
            a.colorMixer = mixer
            let measured = try renderer.measuredHighlights(of: negative, a)
            let glow = try renderer.kernels.glowSource(
                of: renderer.exposedScene(negative, a), model: a.model, saturation: 1,
                estimate: renderer.clippedHighlightEstimate(negative, measured: measured, a), measured: measured, lit: Halation.litArgument)
            let developed = try renderer.kernels.glowSource(
                of: renderer.kernels.colorMixed(negative.image, mixer), model: a.model, saturation: 1, estimate: nil, measured: nil,
                lit: Halation.litArgument)
            return (try Kernels.floats(glow), try Kernels.floats(developed))
        }
        let (before, after) = (try sources(.init()), try sources(Self.mixer(\.saturation) { _ in -1 }))
        var (boosted, turned) = (0, 0)
        for i in stride(from: 0, to: before.glow.count, by: 4) where before.glow[i + 1] > 3 * before.exposure[i + 1] {
            boosted += 1
            let redOverGreen = before.glow[i] / before.glow[i + 1]
            if abs(redOverGreen / (after.exposure[i] / after.exposure[i + 1]) - 1) > 0.1 { turned += 1 }
            // Gray light exposes the layers in one fixed ratio, whatever the boost.
            for layer in 0..<3 {
                let (glow, developed) = (after.glow[i + layer] / after.glow[i + 1], after.exposure[i + layer] / after.exposure[i + 1])
                #expect(abs(glow / developed - 1) < 0.01, "layer \(layer): \(glow) vs \(developed)")
            }
        }
        #expect(boosted > 20 && turned > 20, "\(boosted) boosted pixels, \(turned) with a color to lose")
    }

    /// The lab's soft-clip share is taken again from the unmixed light: draining a lamp's color keeps its boost.
    @Test func theLabTuningKeepsTheUnmixedSoftClipShare() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let (negative, _) = Self.orangeLamps()
        var tuning = HalationTuning()
        tuning.softClipStops = 5
        func glow(_ mixer: ColorMixer) throws -> Float {
            var a = CuratedLooks.nightGlow
            a.colorMixer = mixer
            let pixels = try Kernels.floats(
                renderer.kernels.halationGlow(
                    of: renderer.exposedScene(negative, a), model: a.model, saturation: 1,
                    estimate: renderer.clippedHighlightEstimate(negative, measured: nil, a), tuning: tuning))
            return stride(from: 1, to: pixels.count, by: 4).reduce(0) { $0 + pixels[$1] }
        }
        let ratio = try glow(Self.mixer(\.saturation) { _ in -1 }) / glow(.init())
        #expect(ratio > 0.5 && ratio < 2, "\(ratio)")
    }

    // MARK: Storage

    @Test func editedBandsRoundTripAndMissingBandsAreNeutral() throws {
        let mixer = Self.mixer { $0[.aqua] = .init(hue: 0.1, saturation: -0.2, luminance: 0.3) }
        #expect(try JSONDecoder().decode(ColorMixer.self, from: JSONEncoder().encode(mixer)) == mixer)
        #expect(try String(decoding: JSONEncoder().encode(ColorMixer()), as: UTF8.self) == "{}")
        let later = #"{"aqua": {"hue": 0.1, "saturation": -0.2, "luminance": 0.3}, "teal": {"hue": 1}}"#
        #expect(try JSONDecoder().decode(ColorMixer.self, from: Data(later.utf8)) == mixer)
    }

    @Test func clampsToItsRange() {
        let clamped = Self.mixer { $0[.red] = .init(hue: 3, saturation: -2, luminance: 0.5) }.clamped()
        #expect(clamped[.red] == .init(hue: 1, saturation: -1, luminance: 0.5))
    }
}
