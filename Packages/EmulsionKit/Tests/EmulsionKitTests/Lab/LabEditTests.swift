import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit
@testable import EmulsionLab

struct LabEditTests {
    @Test func resettingAGroupRestoresOnlyItsPart() {
        var reference = Adjustments()
        (reference.halation, reference.grain, reference.lightLeak, reference.lightLeakVariation) = (0.6, 0.3, 0.2, 4)
        var edit = LabFixtures.tunedEdit
        (edit.adjustments.halation, edit.adjustments.highlightEnergyStops, edit.adjustments.grain) = (0.1, 3, 0.9)
        edit.adjustments.warmth = 0.4

        var halation = edit
        halation.resetToApproved(.halation, reference: reference)
        #expect(halation.tuning.halation == LabTuning.approved.halation)
        #expect(halation.adjustments.halation == 0.6 && halation.adjustments.highlightEnergyStops == 0)
        #expect(halation.tuning.grain == edit.tuning.grain && halation.adjustments.grain == 0.9)

        var grain = edit
        grain.resetToApproved(.grain, reference: reference)
        #expect(grain.tuning.grain == LabTuning.approved.grain && grain.adjustments.grain == 0.3)
        #expect(grain.tuning.halation == edit.tuning.halation)

        var leak = edit
        leak.resetToApproved(.lightLeak, reference: reference)
        #expect(leak.adjustments.lightLeak == 0.2 && leak.adjustments.lightLeakVariation == 4)
        #expect(leak.tuning == edit.tuning)
        for reset in [halation, grain, leak] { #expect(reset.adjustments.warmth == 0.4 && reset.adjustments.seed == 321) }
    }

    /// The editor's backing menu changes the backing and the lamp energy together, so the reset returns both (MOV-143).
    @Test func resettingHalationReturnsTheBacking() {
        var edit = LabEdit()
        edit.adjustments.hasAntihalationBacking = false
        edit.resetToApproved(.halation, reference: Adjustments())
        #expect(edit.adjustments == Adjustments())
    }

    @Test func resettingHalationOnAnotherStockThanTheReferenceRestsTheGreenShareAtNil() {
        var edit = LabFixtures.tunedEdit
        edit.adjustments.stock = .tungsten
        edit.greenShare = 0.4
        edit.resetToApproved(.halation, reference: Adjustments())
        #expect(edit.tuning.halation == LabTuning.approved.halation)
    }

    @Test func aHugeLightLeakVariationClampsInsteadOfTrapping() {
        var edit = LabEdit()
        let range = Adjustments.lightLeakVariationRange
        edit.lightLeakVariation = 1e300
        #expect(edit.adjustments.lightLeakVariation == range.upperBound)
        edit.lightLeakVariation = -1e300
        #expect(edit.adjustments.lightLeakVariation == range.lowerBound)
    }

    @Test func reseedingAdvancesTheOffsetAndWraps() {
        var edit = LabEdit()
        edit.reseedGrain()
        #expect(edit.tuning.grain.seedOffset == 1)
        edit.tuning.grain.seedOffset = PrintGrainTuning.seedOffsetRange.upperBound
        edit.reseedGrain()
        #expect(edit.tuning.grain.seedOffset == PrintGrainTuning.seedOffsetRange.lowerBound)
        #expect(edit.adjustments.seed == 0, "the photo's seed is untouched")
    }

    @Test func causesCollapseRepeatsWithACount() {
        for variation in Adjustments.lightLeakVariationRange.prefix(64) {
            var edit = LabEdit()
            edit.adjustments.lightLeakVariation = variation
            let raw = edit.adjustments.lightLeakCauses(aspect: 0.75)
            let shown = edit.lightLeakCauses(aspect: 0.75)
            #expect(Set(raw).count == shown.count)
            let total = shown.reduce(0) { sum, cause in
                sum + (cause.split(separator: "×").last.flatMap { Int($0) } ?? 1)
            }
            #expect(total == raw.count, "variation \(variation): \(shown)")
        }
    }

    @Test func roundTripsThroughJSON() throws {
        let edit = LabFixtures.tunedEdit
        #expect(try JSONDecoder().decode(LabEdit.self, from: JSONEncoder().encode(edit)) == edit)
    }
}

struct LabComparisonTests {
    @Test func holdModesTakeOutOnlyTheirEffects() throws {
        var edit = LabFixtures.tunedEdit
        (edit.adjustments.halation, edit.adjustments.grain, edit.adjustments.scanToning) = (0.5, 0.4, 0.7)
        #expect(LabHoldMode.original.edit(holding: edit) == nil)

        let bare = try #require(LabHoldMode.withoutEffects.edit(holding: edit))
        #expect(bare.adjustments.halation == 0 && bare.adjustments.grain == 0 && bare.adjustments.lightLeak == 0)
        #expect(bare.adjustments.scanToning == 0.7 && bare.tuning == edit.tuning)

        let noHalation = try #require(LabHoldMode.withoutHalation.edit(holding: edit))
        #expect(noHalation.adjustments.halation == 0 && noHalation.adjustments.grain == 0.4 && noHalation.adjustments.lightLeak == 0.4)

        let noGrain = try #require(LabHoldMode.withoutGrain.edit(holding: edit))
        #expect(noGrain.adjustments.grain == 0 && noGrain.adjustments.halation == 0.5)
    }

    @Test func slotsKeepThePhotosSeedAndWhiteBalance() throws {
        var current = LabEdit()
        current.adjustments.seed = 77
        current.adjustments.whiteBalance = CameraWhiteBalance(temperature: 4000, tint: 5)
        var saved = LabFixtures.tunedEdit
        saved.adjustments.whiteBalance = CameraWhiteBalance(temperature: 6500, tint: 0)
        var slots = LabSlots()
        slots.save(saved, to: .b)

        let applied = try #require(slots.applying(.b, to: current))
        #expect(applied.adjustments.seed == 77 && applied.adjustments.whiteBalance == current.adjustments.whiteBalance)
        #expect(applied.tuning == saved.tuning && applied.adjustments.lightLeak == saved.adjustments.lightLeak)
        #expect(slots.applying(.a, to: current) == nil)
    }

    @Test func togglingFlipsBetweenSavedSlots() {
        var slots = LabSlots()
        #expect(slots.toggle(applyingTo: LabEdit()) == nil, "nothing saved")
        var a = LabEdit()
        a.adjustments.grain = 0.1
        var b = LabEdit()
        b.adjustments.grain = 0.9
        slots.save(a, to: .a)
        #expect(slots.toggle(applyingTo: LabEdit()) == nil, "only the active slot is saved")
        slots.save(b, to: .b)
        #expect(slots.toggle(applyingTo: LabEdit())?.adjustments.grain == 0.1)
        #expect(slots.active == .a)
        #expect(slots.toggle(applyingTo: LabEdit())?.adjustments.grain == 0.9)
        #expect(slots.active == .b)
    }
}

@MainActor struct LabLooksTests {
    @Test func theLabLooksAreThreeCuratedAndOneProvisional() throws {
        let names = LabLooks.recipes.map(\.name)
        #expect(names == ["Everyday", "Night Glow", "Cinema", "Warm Portrait · provisional"])
        let provisional = try #require(LabLooks.recipes.last)
        #expect(LabLooks.isProvisional(provisional))
        #expect(LabLooks.recipes.dropLast().allSatisfy { !LabLooks.isProvisional($0) })
        #expect(provisional.summary == "Provisional: not yet checked against real film (MOV-184).")
        let a = provisional.adjustments
        #expect(a.stock == .standard && a.warmth == 0.12 && a.color == -0.05 && a.highlights == 0.2 && a.shadows == 0.15)
        #expect(a.grain == 0.25 && a.halation == 0.2)
        for curated in LabLooks.recipes.dropLast() { #expect(CuratedLooks.recipes.contains(curated)) }
    }

    @Test func originalSeedIsReplacedInMemoryWithoutChangingSavedLooks() throws {
        let library = TestLibrary()
        let provisional = try #require(LabLooks.recipes.first(where: LabLooks.isProvisional))
        let oldStore = RecipeStore(folder: library.folder)
        let original = try #require(LabLooks.originalWarmPortrait)
        var paper = original.adjustments
        paper.printMaterial = .paper
        let custom = try oldStore.save(name: original.name, adjustments: paper)
        let seed = try oldStore.save(name: original.name, adjustments: original.adjustments)
        let index = library.folder.appending(path: StoredFileName.recipes)
        let before = try Data(contentsOf: index)
        func reopen() -> RecipeStore {
            let store = RecipeStore(folder: library.folder, defaults: library.settingsDefaults)
            LabLooks.offerProvisionalLooks(in: store)
            return store
        }
        let upgraded = reopen()
        LabLooks.offerProvisionalLooks(in: upgraded)
        #expect(upgraded.recipes == [provisional, custom])
        try upgraded.delete(provisional)
        #expect(reopen().recipes == [custom])
        #expect(try Data(contentsOf: index) == before)
        #expect(RecipeStore(folder: library.folder).recipes == [custom, seed])
    }

    @Test func deletionInAnOlderLabSurvivesUpgrade() throws {
        let library = TestLibrary()
        let oldStore = RecipeStore(folder: library.folder)
        let original = try #require(LabLooks.originalWarmPortrait)
        let seed = try oldStore.save(name: original.name, adjustments: original.adjustments)
        try oldStore.delete(seed)

        let upgraded = RecipeStore(folder: library.folder, defaults: library.settingsDefaults)
        LabLooks.offerProvisionalLooks(in: upgraded)
        #expect(upgraded.recipes.isEmpty)
    }

    @Test func savingAnIdenticalCopyAfterUpgradeKeepsItIndependent() throws {
        let library = TestLibrary()
        let store = RecipeStore(folder: library.folder, defaults: library.settingsDefaults)
        LabLooks.offerProvisionalLooks(in: store)
        let provisional = try #require(store.recipes.first)
        let copy = try store.save(name: provisional.name, adjustments: provisional.adjustments)
        try store.delete(provisional)

        let reopened = RecipeStore(folder: library.folder, defaults: library.settingsDefaults)
        LabLooks.offerProvisionalLooks(in: reopened)
        #expect(reopened.recipes == [copy])
    }

    @Test func theProvisionalLookIsNeverCuratedOrSaved() {
        let library = TestLibrary()
        let store = RecipeStore(folder: library.folder)
        #expect(!CuratedLooks.recipes.contains(where: LabLooks.isProvisional))
        #expect(!store.recipes.contains(where: LabLooks.isProvisional))
        #expect(Set(CuratedLooks.recipes.map(\.id)).count == CuratedLooks.recipes.count)
        #expect(!CuratedLooks.recipes.map(\.id).contains(LabLooks.provisionalID))
    }
}
