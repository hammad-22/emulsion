import EmulsionCore
import Testing

@testable import EmulsionKit

struct AdjustmentGroupTests {
    /// The grain seed, and the night-film settings only a curated look sets so far (MOV-148: rating, the
    /// clipped-highlight estimate and scan toning; whether they get sliders is an owner decision).
    static let withoutSlider: Set<String> = ["seed", "ratingStops", "highlightEnergyStops", "scanToning"]

    @Test func everyEditableValueHasExactlyOneControl() {
        // Every Double the engine reads except the seed and the look-only settings should have a slider; a new one
        // added to Adjustments fails here until it gets one or is listed above.
        let editable = Mirror(reflecting: Adjustments()).children.filter {
            $0.value is Double && !Self.withoutSlider.contains($0.label ?? "")
        }
        let controls = AdjustmentGroup.allCases.flatMap { $0.controls(whiteBalanceAsShot: nil) }
        #expect(controls.count == editable.count)
        #expect(Set(controls.map(\.keyPath)).count == controls.count)
        var probe = Adjustments()
        for (i, control) in controls.enumerated() { probe[keyPath: control.keyPath] = Double(1000 + i) }
        let reached = Mirror(reflecting: probe).children.compactMap { $0.value as? Double }.filter { $0 >= 1000 }
        #expect(reached.count == editable.count, "each control writes a different value")
    }

    @Test func defaultsSitInsideTheirRanges() {
        let defaults = Adjustments()
        for control in AdjustmentGroup.allCases.flatMap({ $0.controls(whiteBalanceAsShot: nil) }) {
            #expect(control.range.contains(defaults[keyPath: control.keyPath]), "\(control.id)")
        }
    }

    @Test(arguments: RenderProcess.allCases)
    func rangesMatchWhatTheEngineClampsTo(process: RenderProcess) {
        for control in AdjustmentGroup.allCases.flatMap({ $0.controls(whiteBalanceAsShot: nil) }) {
            var low = Adjustments()
            low.process = process
            low[keyPath: control.keyPath] = -100
            var high = low
            high[keyPath: control.keyPath] = 100
            #expect(low.clamped()[keyPath: control.keyPath] == control.range.lowerBound, "\(control.id)")
            #expect(high.clamped()[keyPath: control.keyPath] == control.range.upperBound, "\(control.id)")
        }
    }

    /// Reset returns each process to its own default: digicam Noise 0.75, not film grain's 0.35.
    @Test func resetDefaultsFollowTheProcess() throws {
        let digicam = Adjustments.defaults(for: .digicam)
        let look = try #require(CuratedLooks.recipes.first { $0.adjustments.process == .digicam }).adjustments
        #expect((digicam.grain, digicam.halation) == (look.grain, look.halation))
        #expect(digicam.grain != Adjustments().grain)
        #expect(Adjustments.defaults(for: .film) == Adjustments())
    }

    @Test func valuesShowWithSignAndUnit() {
        let exposure = AdjustmentGroup.light.controls(whiteBalanceAsShot: nil)[0]
        #expect(exposure.formatted(0.7) == "+0.7 EV")
        #expect(exposure.formatted(0) == "0.0 EV")
        let warmth = AdjustmentGroup.color.controls(whiteBalanceAsShot: nil)[0]
        #expect(warmth.formatted(-0.35) == "-35")
    }

    /// The last control of each group, so the lookup can't just stop at a group's first.
    @Test(arguments: AdjustmentGroup.allCases)
    func oneMovedRulerIsTheChangedControl(group: AdjustmentGroup) throws {
        let control = try #require(group.controls(whiteBalanceAsShot: Self.asShot).last)
        var moved = Adjustments()
        moved[keyPath: control.keyPath] = control.range.upperBound
        let changed = try #require(AdjustmentGroup.changedControl(from: Adjustments(), to: moved, whiteBalanceAsShot: Self.asShot))
        #expect(changed.group == group)
        #expect(changed.control == control.id)
    }

    @Test func resetAndUnchangedEditsHaveNoSingleChangedControl() {
        var edited = Adjustments()
        edited.exposure = 1
        edited.grain = 0.9
        #expect(AdjustmentGroup.changedControl(from: edited, to: Adjustments(), whiteBalanceAsShot: nil) == nil, "a reset changes several")
        #expect(AdjustmentGroup.changedControl(from: edited, to: edited, whiteBalanceAsShot: nil) == nil)
    }
}

// MARK: White balance rulers (MOV-137)

extension AdjustmentGroupTests {
    static let asShot = CameraWhiteBalance(temperature: 5200, tint: 8)

    private static func whiteBalanceControls() throws -> (temperature: AdjustmentControl, tint: AdjustmentControl) {
        let controls = AdjustmentGroup.whiteBalance.controls(whiteBalanceAsShot: asShot)
        try #require(controls.count == 2)
        return (controls[0], controls[1])
    }

    @Test func onlyAPhotoWithAnAsShotWhiteBalanceHasTheGroup() {
        #expect(AdjustmentGroup.available(whiteBalanceAsShot: nil) == [.light, .color, .texture])
        #expect(AdjustmentGroup.available(whiteBalanceAsShot: Self.asShot) == [.light, .whiteBalance, .color, .texture])
        #expect(AdjustmentGroup.whiteBalance.controls(whiteBalanceAsShot: nil).isEmpty)
    }

    @Test func whiteBalanceRulersRestAtAsShot() throws {
        let (temperature, tint) = try Self.whiteBalanceControls()
        let untouched = Adjustments()
        #expect(temperature.formatted(untouched[keyPath: temperature.keyPath]) == "5,200 K")
        #expect(tint.formatted(untouched[keyPath: tint.keyPath]) == "+8")
        for control in [temperature, tint] { #expect(control.range.contains(untouched[keyPath: control.keyPath])) }
    }

    @Test func movingOneRulerKeepsTheOtherAsShot() throws {
        let (temperature, tint) = try Self.whiteBalanceControls()
        var adjustments = Adjustments()
        adjustments[keyPath: temperature.keyPath] = TemperatureScale.rulerValue(kelvin: 3200)
        let warmer = try #require(adjustments.whiteBalance)
        #expect(abs(warmer.temperature - 3200) < 1e-6)
        #expect(warmer.tint == 8)

        adjustments[keyPath: tint.keyPath] = -20
        #expect(adjustments.whiteBalance?.tint == -20)
        #expect(abs((adjustments.whiteBalance?.temperature ?? 0) - 3200) < 1e-6)
    }

    /// The ruler's detent and Reset write the as-shot value back; so does a drag that stops
    /// within a tenth of a tick of it.
    @Test func backAtAsShotThePhotoIsUnedited() throws {
        let (temperature, tint) = try Self.whiteBalanceControls()
        let asShotValues = (Adjustments()[keyPath: temperature.keyPath], Adjustments()[keyPath: tint.keyPath])
        var adjustments = Adjustments()
        adjustments[keyPath: temperature.keyPath] = TemperatureScale.rulerValue(kelvin: 7000)
        adjustments[keyPath: tint.keyPath] = 30
        adjustments[keyPath: temperature.keyPath] = asShotValues.0 + temperature.increment / 20
        #expect(adjustments.whiteBalance != nil, "the tint is still moved")
        adjustments[keyPath: tint.keyPath] = asShotValues.1 - tint.increment / 20
        #expect(adjustments.whiteBalance == nil)
        #expect(adjustments == Adjustments())

        adjustments[keyPath: tint.keyPath] = asShotValues.1 + tint.increment / 5
        #expect(adjustments.whiteBalance != nil, "a fifth of a tick is a change")
    }

    /// On a stock with a film balance (the tungsten stock, MOV-148) the rulers rest at it, not as shot:
    /// they show what the photo develops at (`developWhiteBalance`), and Reset returns there.
    @Test func onATungstenStockTheRulersRestAtTheFilmBalance() throws {
        let (temperature, tint) = try Self.whiteBalanceControls()
        var adjustments = Adjustments()
        adjustments.stock = .tungsten
        #expect(temperature.formatted(adjustments[keyPath: temperature.keyPath]) == "3,200 K")
        #expect(tint.formatted(adjustments[keyPath: tint.keyPath]) == "0")
        for control in [temperature, tint] {
            #expect(control.neutral(in: adjustments) == adjustments[keyPath: control.keyPath], "\(control.id) rests here")
        }

        adjustments[keyPath: temperature.keyPath] = TemperatureScale.rulerValue(kelvin: Self.asShot.temperature)
        #expect(adjustments.whiteBalance == CameraWhiteBalance(temperature: Self.asShot.temperature, tint: 0))
        #expect(adjustments.developWhiteBalance == adjustments.whiteBalance)

        adjustments[keyPath: temperature.keyPath] = temperature.neutral(in: adjustments)
        #expect(adjustments.whiteBalance == nil, "Reset returns to the film balance")
        #expect(adjustments.developWhiteBalance == CameraWhiteBalance(temperature: 3200, tint: 0))
    }

    @Test func temperatureRulerCoversApplesRangeInEqualMiredSteps() throws {
        let (temperature, tint) = try Self.whiteBalanceControls()
        #expect(temperature.formatted(temperature.range.lowerBound) == "2,000 K")
        #expect(temperature.formatted(temperature.range.upperBound) == "50,000 K")
        #expect(temperature.range.lowerBound < temperature.range.upperBound, "a higher value is a higher kelvin")
        #expect(tint.range == CameraWhiteBalance.tintRange)
        var extreme = Adjustments()
        extreme[keyPath: temperature.keyPath] = temperature.range.upperBound
        extreme[keyPath: tint.keyPath] = tint.range.lowerBound
        #expect(extreme.clamped() == extreme, "the rulers stay inside what the engine clamps to")
    }

    @Test func theTwoTintsHaveDifferentVoiceOverLabelsAndIdentities() throws {
        let controls = AdjustmentGroup.allCases.flatMap { $0.controls(whiteBalanceAsShot: Self.asShot) }
        for process in RenderProcess.allCases {
            #expect(Set(controls.map { $0.accessibilityLabel(for: process) }).count == controls.count)
        }
        #expect(Set(controls.map(\.id)).count == controls.count)
    }

    /// The digicam process renames two texture controls, for VoiceOver too; ids, key paths and
    /// ranges are shared, so a selection survives switching process.
    @Test func digicamRenamesTheTextureControlsOnly() {
        let controls = AdjustmentGroup.allCases.flatMap { $0.controls(whiteBalanceAsShot: Self.asShot) }
        let renamed = controls.filter { $0.title(for: .digicam) != $0.title(for: .film) }
        #expect(renamed.map(\.id) == ["Grain", "Halation"])
        let digicam = AdjustmentGroup.texture.controls(whiteBalanceAsShot: nil, process: .digicam)
        #expect(digicam.map { $0.title(for: .digicam) } == ["Noise", "Processing"])
        #expect(digicam.map { $0.accessibilityLabel(for: .digicam) } == ["Noise", "Processing"])
        let film = AdjustmentGroup.texture.controls(whiteBalanceAsShot: nil)
        #expect(film.map { $0.title(for: .film) } == ["Grain", "Halation", "Light Leak"])
        #expect(film.map { $0.accessibilityLabel(for: .film) } == ["Grain", "Halation", "Light Leak"])
    }
}

// MARK: Light leak (MOV-150)

extension AdjustmentGroupTests {
    private static func lightLeakControl(_ process: RenderProcess = .film) -> AdjustmentControl? {
        AdjustmentGroup.texture.controls(whiteBalanceAsShot: nil, process: process).first { $0.keyPath == \.lightLeak }
    }

    @Test func theLightLeakIsATextureControlOfFilmOnly() throws {
        let control = try #require(Self.lightLeakControl())
        #expect(control.title(for: .film) == "Light Leak" && control.accessibilityLabel(for: .film) == "Light Leak")
        #expect(control.shuffleAccessibilityLabel == "Shuffle Light Leak")
        let tungsten800 = try #require(CuratedLooks.recipes.first { $0.adjustments.stock == .tungsten }).adjustments
        #expect(control.range == 0...1 && control.neutral(in: tungsten800) == 0)
        #expect(Self.lightLeakControl(.digicam) == nil)
        #expect(AdjustmentGroup.texture.controls(whiteBalanceAsShot: nil).filter { $0.shuffleAccessibilityLabel != nil }.count == 1)
    }

    /// Shuffle changes only the variation, and only while there is a leak to change.
    @Test func shuffleChangesOnlyTheVariationOfALeak() throws {
        let control = try #require(Self.lightLeakControl())
        var adjustments = Adjustments()
        #expect(!control.canShuffle(adjustments), "no leak, nothing to shuffle")
        adjustments.lightLeak = 0.6
        #expect(control.canShuffle(adjustments))
        let shuffled = control.shuffled(adjustments)
        #expect(shuffled.lightLeakVariation != adjustments.lightLeakVariation)
        var unchanged = shuffled
        unchanged.lightLeakVariation = adjustments.lightLeakVariation
        #expect(unchanged == adjustments)
        let grain = try #require(AdjustmentGroup.texture.controls(whiteBalanceAsShot: nil).first { $0.keyPath == \.grain })
        #expect(!grain.canShuffle(adjustments) && grain.shuffled(adjustments) == adjustments)
    }

    /// A recipe carries its leak and variation to a photo, keeping the photo's grain seed.
    @Test func aRecipeCarriesItsLightLeak() throws {
        var look = Adjustments()
        (look.lightLeak, look.lightLeakVariation) = (0.4, 31)
        let recipe = try Recipe(name: "Leaky", adjustments: look)
        var photo = Adjustments()
        photo.seed = 5
        let applied = recipe.applying(to: photo)
        #expect((applied.lightLeak, applied.lightLeakVariation, applied.seed) == (0.4, 31, 5))
    }
}

// MARK: Film backing (MOV-143)

extension AdjustmentGroupTests {
    @Test func onlyFilmHalationOffersTheBacking() {
        func offering(_ process: RenderProcess) -> [String] {
            AdjustmentGroup.allCases.flatMap { $0.controls(whiteBalanceAsShot: nil, process: process) }.filter(\.offersBacking).map(\.id)
        }
        #expect(offering(.film) == ["Halation"])
        #expect(offering(.digicam).isEmpty)
    }

    @Test func onlyFilmColorOffersThePaperPrint() {
        #expect(AdjustmentGroup.allCases.filter { $0.offersPaperPrint(process: .film) } == [.color])
        #expect(!AdjustmentGroup.allCases.contains { $0.offersPaperPrint(process: .digicam) })
    }

    /// Reset Adjustment returns the ruler only; the backing has its own menu.
    @Test func resettingHalationKeepsTheBacking() throws {
        let halation = try #require(AdjustmentGroup.texture.controls(whiteBalanceAsShot: nil).first { $0.offersBacking })
        var edit = Adjustments()
        (edit.hasAntihalationBacking, edit.halation) = (false, 1)
        edit[keyPath: halation.keyPath] = halation.neutral(in: edit)
        #expect(edit.halation == Adjustments().halation && !edit.hasAntihalationBacking)
    }

    @Test(arguments: [true, false])
    func aRecipeCarriesItsBacking(hasBacking: Bool) throws {
        var look = Adjustments()
        look.hasAntihalationBacking = hasBacking
        let shared = try Recipe.decode(Recipe(name: "Shared", adjustments: look).encoded())
        #expect(shared.applying(to: Adjustments()) == look)
    }
}
