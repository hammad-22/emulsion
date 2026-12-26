import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit
@testable import EmulsionLab

struct LabReadoutTests {
    static var fixedEdit: LabEdit {
        var edit = LabFixtures.tunedEdit
        edit.adjustments.exposure = 0.3
        edit.adjustments.whiteBalance = CameraWhiteBalance(temperature: 5600, tint: 8)
        return edit
    }

    static let pair = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    @Test func theReadoutIsStable() {
        let text = LabReadout.text(
            edit: Self.fixedEdit, look: "Everyday", capture: LabFixtures.capture(pair: Self.pair, index: 1, gap: 0.4125),
            photoName: "/private/var/mobile/Containers/ABCD.dng", aspect: 0.75)
        #expect(text == Self.expected, "\(text)")
    }

    @Test func theReadoutHoldsNoPathOrLocation() {
        let text = LabReadout.text(
            edit: Self.fixedEdit, capture: LabFixtures.capture(), photoName: "/Users/someone/Library/ABCD.dng", aspect: 0.75)
        #expect(!text.contains("/Users") && !text.contains("someone") && !text.contains("Library"))
        for word in ["latitude", "longitude", "GPS", "location", "2026", "capturedAt"] { #expect(!text.contains(word), "\(word)") }
    }

    @Test func aReferenceMarksWhatDiffersFromIt() {
        var reference = LabEdit()
        reference.adjustments.grain = 0.5
        let text = LabReadout.text(edit: LabEdit(), reference: reference)
        #expect(text.contains("grain.amount: 35 * (reference 50)"))
        #expect(text.contains("halation.amount: 35\n"))
    }

    @Test func theReadoutListsTheMixersMovedBands() {
        var (edit, reference) = (LabEdit(), LabEdit())
        edit.adjustments.colorMixer[.blue].luminance = -0.7
        reference.adjustments.colorMixer[.green].hue = 0.2
        let text = LabReadout.text(edit: edit, reference: reference)
        #expect(text.contains("mixer.blue.luminance: -70 * (reference 0)") || text.contains("mixer.blue.luminance: −70 * (reference 0)"))
        #expect(text.contains("mixer.green.hue: 0 * (reference +20)"))
        #expect(!text.contains("mixer.red"))
    }

    @Test func changedTuningListsOnlyTheTuning() {
        #expect(LabReadout.changedTuning(LabEdit()).isEmpty)
        var edit = LabEdit()
        edit.adjustments.grain = 0.9
        #expect(LabReadout.changedTuning(edit).isEmpty, "the ordinary edit isn't tuning")
        #expect(
            LabReadout.changedTuning(Self.fixedEdit) == ["halation.returnGain=+0.5 stops", "grain.cellScale=1.50×", "grain.seedOffset=3"])
    }

    @Test func theSettingsFileRoundTrips() throws {
        let file = LabSettingsFile(
            edit: Self.fixedEdit, capture: LabFixtures.capture(), look: "Night Glow", created: Date(timeIntervalSince1970: 1_800_000_000))
        let data = try file.encoded()
        #expect(try LabSettingsFile.decode(data) == file)
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains("\"recipeFormatVersion\" : \(Recipe.formatVersion)") && json.contains("\"engineModel\""))
        #expect(json.contains("\"created\" : \"2027-01-15T08:00:00Z\""))
    }

    @Test func theExifCommentIsOneShortLineOfSettings() throws {
        var extreme = Self.fixedEdit
        for control in LabControlGroup.allCases.flatMap(\.allControls) {
            extreme[keyPath: control.keyPath] = control.snapped(control.range.upperBound * 0.987_654_321)
        }
        let comment = LabSettingsFile(edit: extreme, capture: LabFixtures.capture(), look: String(repeating: "L", count: 80))
            .exifComment()
        #expect(comment.count <= LabSettingsFile.maximumCommentLength)
        #expect(!comment.contains("\n"))
        #expect(!comment.contains("capturedAt") && !comment.contains("8064"), "settings and device only")
        #expect(comment.contains("iPhone") || comment.contains("Mac") || comment.contains("\"device\""))
        struct Decoded: Decodable { let edit: LabEdit }
        #expect(try JSONDecoder().decode(Decoded.self, from: Data(comment.utf8)).edit == extreme)
    }

    /// Past the limit the comment falls back to the changed tuning, then to a pointer to the settings file; always whole
    /// JSON within the limit. A longer look name stands in for a longer edit.
    @Test func anOverlongExifCommentIsStillWholeJSON() throws {
        let long = 0.123_456_789_012_345_6
        var edit = Self.fixedEdit
        for control in LabControlGroup.allCases.flatMap(\.allControls) {
            let range = control.range
            edit[keyPath: control.keyPath] = control.snapped(range.lowerBound + (range.upperBound - range.lowerBound) * long)
        }
        var shapes: Set<String> = []
        for lookLength in stride(from: 0, through: 2_100, by: 25) {
            let look = String(repeating: "L", count: lookLength)
            let comment = LabSettingsFile(edit: edit, look: look).exifComment()
            #expect(comment.utf8.count <= LabSettingsFile.maximumCommentLength, "look of \(lookLength)")
            let object = try #require(try JSONSerialization.jsonObject(with: Data(comment.utf8)) as? [String: Any])
            if object["edit"] != nil {
                shapes.insert("edit")
                #expect(object["look"] as? String == look)
            } else if let changed = object["changedTuning"] as? [String] {
                shapes.insert("changed")
                #expect(changed == LabReadout.changedTuning(edit) && object["look"] as? String == look && object["device"] != nil)
            } else {
                shapes.insert("pointer")
                #expect(comment == LabSettingsFile.settingsFileOnlyComment)
            }
        }
        #expect(shapes == ["edit", "changed", "pointer"])
    }

    static let expected = """
        Emulsion lab readout
        photo: ABCD.dng

        [Capture]
        device: iPhone18,2
        format: proRAW
        requestedResolution: full
        rawSize: 8064 × 6048 px
        lens: wide
        exposureTime: 1/120 s
        iso: 80
        aperture: f/1.8
        focalLength: 6.86 mm
        flash: off
        flashFired: false
        pair: frame 2 of 2, gap 0.413 s

        [Look]
        look: Everyday
        process: film
        stock: standard
        backing: remJet
        print: film
        rating: 0.00 stops
        seed: 321

        [Light]
        exposure: +0.30 stops * (approved 0.00 stops)
        highlights: 0
        shadows: 0

        [Color]
        whiteBalance: 5600 K, tint +8
        warmth: 0
        tint: 0
        color: 0
        scanToning: 0

        [Halation]
        halation.amount: 35
        halation.returnGain: +0.5 stops * (approved 0.0 stops)
        halation.baseThickness: 0.127 mm
        halation.frameWidth: 36.0 mm
        halation.greenShare: 3.0%
        halation.highlightEnergy: 0.00 stops
        halation.forwardExponent: 3.3
        halation.supportRadius: 0.50 mm
        halation.softClipStops: 6.0 stops
        halation.extendedAreaStops: 2.0 stops
        halation.highlightStartShare: 85%
        halation.highlightFullShare: 90%
        halation.litSurroundLower: 12%
        halation.litSurroundUpper: 25%
        halation.hardClipLower: 70%
        halation.hardClipUpper: 95%

        [Grain]
        grain.amount: 35
        grain.cellScale: 1.50× * (approved 1.00×)
        grain.coarseWeight: 0.70×
        grain.toneBalance: 0
        grain.speckSpread: 0.90
        grain.colorHint: 12%
        grain.fineOctaveWeight: 0.50×
        grain.coarseScale: 1.70×
        grain.coarseKnee: 45
        grain.speckBase: 0.55
        grain.strength: 0.045
        grain.toneShadowRise: 0.25
        grain.toneHighlightFall: 0.60
        grain.seedOffset: 3 * (approved 0)

        [Light leak]
        lightLeak.amount: 40 * (approved 0)
        lightLeak.variation: 7 * (approved 0)
        lightLeak.causes: base piping, gate seal

        """
}
