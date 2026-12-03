import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit
@testable import EmulsionLab

struct LabControlTests {
    static var controls: [LabControl] { LabControlGroup.allCases.flatMap { $0.controls(for: LabEdit()) } }

    @Test func idsAreUniqueAndEveryControlHasANote() {
        #expect(Set(Self.controls.map(\.id)).count == Self.controls.count)
        for control in Self.controls { #expect(!control.note.isEmpty && !control.title.isEmpty, "\(control.id)") }
    }

    @Test func theDigicamProcessHasNoControls() {
        var edit = LabEdit()
        edit.adjustments.process = .digicam
        for group in LabControlGroup.allCases { #expect(group.controls(for: edit).isEmpty) }
    }

    @Test(arguments: FilmStockChoice.allCases) func neutralIsTheApprovedValue(stock: FilmStockChoice) {
        var tuned = LabFixtures.tunedEdit
        tuned.adjustments.stock = stock
        var approved = Adjustments()
        approved.stock = stock
        for control in Self.controls {
            let neutral = control.neutral(in: tuned)
            #expect(neutral == LabEdit(adjustments: approved, tuning: .approved)[keyPath: control.keyPath], "\(control.id)")
            #expect(control.range.contains(neutral), "\(control.id)")
            if let allowed = control.allowedValues { #expect(allowed.contains(neutral), "\(control.id)") }
        }
        let byID = Dictionary(uniqueKeysWithValues: Self.controls.map { ($0.id, $0) })
        #expect(byID["halation.greenShare"]?.neutral(in: tuned) == approved.halationGreenShare)
        #expect(byID["grain.coarseWeight"]?.neutral(in: tuned) == PrintGrainTuning().coarseWeight)
        #expect(byID["halation.frameWidth"]?.neutral(in: tuned) == HalationTuning().frameWidthMillimetres)
    }

    @Test func everyControlWritesItsKeyPathAndStaysInRange() {
        for control in Self.controls {
            var edit = LabEdit()
            let target = control.snapped(control.range.lowerBound + (control.range.upperBound - control.range.lowerBound) * 0.37)
            edit[keyPath: control.keyPath] = target
            #expect(edit[keyPath: control.keyPath] == target, "\(control.id)")
            #expect(edit != LabEdit() || target == control.neutral(in: LabEdit()), "\(control.id) changed nothing")
            #expect(control.snapped(control.range.upperBound + 100) == control.range.upperBound, "\(control.id)")
            #expect(control.snapped(control.range.lowerBound - 100) == control.range.lowerBound, "\(control.id)")
            var beyond = LabEdit()
            beyond[keyPath: control.keyPath] = control.range.upperBound + 100
            #expect(beyond.clamped()[keyPath: control.keyPath] <= control.range.upperBound, "\(control.id) clamps")
        }
    }

    @Test func eachControlWritesADifferentValue() {
        var probe = LabEdit()
        for control in Self.controls { probe[keyPath: control.keyPath] = control.snapped(control.range.upperBound) }
        for control in Self.controls {
            #expect(probe[keyPath: control.keyPath] == control.snapped(control.range.upperBound), "\(control.id) overwritten")
        }
    }

    @Test func theGreenShareRestsAtTheStocksOwnAsNil() {
        var edit = LabEdit()
        let stock = edit.adjustments.halationGreenShare
        edit.greenShare = 0.3
        #expect(edit.tuning.halation.greenShare == 0.3)
        edit.greenShare = stock
        #expect(edit.tuning.halation.greenShare == nil)
        #expect(edit.tuning.isApproved)
    }

    @Test func frameWidthSnapsAndVariationRounds() {
        var edit = LabEdit()
        edit.frameWidthMillimetres = 30
        #expect(edit.tuning.halation.frameWidthMillimetres == 24)
        edit.frameWidthMillimetres = 50
        #expect(edit.tuning.halation.frameWidthMillimetres == 56)
        edit.lightLeakVariation = 6.6
        #expect(edit.adjustments.lightLeakVariation == 7)
        edit.lightLeakVariation = 1e9
        #expect(edit.adjustments.lightLeakVariation == Adjustments.lightLeakVariationRange.upperBound)
        edit.lightLeakVariation = .nan
        #expect(edit.adjustments.lightLeakVariation == Adjustments.lightLeakVariationRange.upperBound)
    }

    @Test func readoutsCarryTheirUnit() throws {
        let byID = Dictionary(uniqueKeysWithValues: Self.controls.map { ($0.id, $0) })
        func format(_ id: String, _ value: Double) throws -> String { try #require(byID[id]).formatted(value) }
        #expect(try format("halation.amount", 0.35) == "35")
        #expect(try format("halation.returnGain", 0.5) == "+0.5 stops")
        #expect(try format("halation.returnGain", 0) == "0.0 stops")
        #expect(try format("halation.returnGain", -0.04) == "0.0 stops", "no -0")
        #expect(try format("halation.baseThickness", 0.127) == "0.127 mm")
        #expect(try format("halation.frameWidth", 36) == "36.0 mm")
        #expect(try format("halation.greenShare", 0.12) == "12.0%")
        #expect(try format("halation.highlightEnergy", 8.8) == "8.80 stops")
        #expect(try format("grain.cellScale", 1) == "1.00×")
        #expect(try format("grain.toneBalance", -0.25) == "-25")
        #expect(try format("grain.speckSpread", 0.9) == "0.90")
        #expect(try format("lightLeak.variation", 7) == "7")
        #expect(byID["halation.baseThickness"].map { $0.accessibilityValue(0.127) } == "0.127 millimetres")
    }
}
