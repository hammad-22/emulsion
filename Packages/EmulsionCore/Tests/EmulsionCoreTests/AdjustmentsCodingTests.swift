import Foundation
import Testing

@testable import EmulsionCore

/// Edits are stored in every user's library index, so decoding must survive app updates.
struct AdjustmentsCodingTests {
    @Test func missingFieldsKeepTheirDefaults() throws {
        let saved = try JSONDecoder().decode(Adjustments.self, from: Data(#"{"exposure": 1.5}"#.utf8))
        var expected = Adjustments()
        expected.exposure = 1.5
        #expect(saved == expected)
    }

    /// A library saved before RAW white balance existed (MOV-10) develops as shot.
    @Test func editsWithoutAWhiteBalanceDevelopAsShot() throws {
        let saved = try JSONDecoder().decode(
            Adjustments.self, from: Data(#"{"exposure": 0.5, "warmth": 0.2, "grain": 0.1, "seed": 3}"#.utf8))
        #expect(saved.whiteBalance == nil)
        #expect(Adjustments.neutral.whiteBalance == nil)
        #expect(Adjustments().whiteBalance == nil)
    }

    /// Edits saved before the backing existed (MOV-32) keep the default rem-jet backing.
    @Test func editsWithoutABackingUseRemJet() throws {
        let saved = try JSONDecoder().decode(Adjustments.self, from: Data(#"{"halation": 0.5}"#.utf8))
        #expect(saved.backing == .remJet)
        var unbacked = Adjustments()
        unbacked.backing = .unbacked
        #expect(try JSONDecoder().decode(Adjustments.self, from: JSONEncoder().encode(unbacked)).backing == .unbacked)
    }

    /// Edits saved before MOV-148 print with the standard stock at box speed, without the clipped-highlight estimate
    /// or scan toning, exactly as before.
    @Test func editsWithoutTheNightSettingsPrintAsBefore() throws {
        let saved = try JSONDecoder().decode(Adjustments.self, from: Data(#"{"halation": 0.5, "backing": "none"}"#.utf8))
        #expect(saved.stock == .standard && saved.ratingStops == 0 && saved.highlightEnergyStops == 0 && saved.scanToning == 0)
        #expect(saved.lightLeak == 0 && saved.lightLeakVariation == 0)
        #expect(saved.colorMixer.isNeutral)
        #expect(saved.printMaterial == .film)
        #expect(saved.framing == Framing())
    }

    /// An edit saved by a later version with a stock this one doesn't know prints with the standard stock and keeps
    /// its other settings, rather than making the library unreadable.
    @Test func anUnknownStockPrintsWithTheStandardStock() throws {
        let saved = try JSONDecoder().decode(
            Adjustments.self, from: Data(#"{"stock": "infrared", "exposure": 0.5, "scanToning": 1}"#.utf8))
        #expect(saved.stock == .standard && saved.exposure == 0.5 && saved.scanToning == 1)
    }

    /// Likewise an unknown backing prints with rem-jet, the default (MOV-128).
    @Test func anUnknownBackingPrintsWithRemJet() throws {
        let saved = try JSONDecoder().decode(
            Adjustments.self, from: Data(#"{"backing": "carbon", "exposure": 0.5, "stock": "tungsten"}"#.utf8))
        #expect(saved.backing == .remJet && saved.exposure == 0.5 && saved.stock == .tungsten)
    }

    /// Likewise an unknown print material prints on film, the default (MOV-213).
    @Test func anUnknownPrintMaterialPrintsOnFilm() throws {
        let saved = try JSONDecoder().decode(Adjustments.self, from: Data(#"{"printMaterial": "canvas", "exposure": 0.5}"#.utf8))
        #expect(saved.printMaterial == .film && saved.exposure == 0.5)
    }

    /// Likewise a framing in a form this version can't read shows the whole photo (MOV-236); one with fields missing or
    /// added reads what it has.
    @Test func anUnknownFramingShowsTheWholePhoto() throws {
        func framing(_ json: String) throws -> Framing {
            let saved = try JSONDecoder().decode(Adjustments.self, from: Data(#"{"exposure": 0.5, "framing": \#(json)}"#.utf8))
            #expect(saved.exposure == 0.5)
            return saved.framing
        }
        #expect(try framing(#"{"crop": "square"}"#) == Framing())
        #expect(try framing("[1, 2]") == Framing())
        var turned = Framing()
        turned.quarterTurns = 3
        #expect(try framing(#"{"quarterTurns": 3, "perspective": 0.2}"#) == turned)
    }

    @Test func everyFieldRoundTrips() throws {
        let edited = Adjustments.everyFieldEdited
        #expect(Mirror(reflecting: edited).children.count == 21, "a new field needs a line in init(from:) and here")
        #expect(try JSONDecoder().decode(Adjustments.self, from: JSONEncoder().encode(edited)) == edited)
    }
}

extension Adjustments {
    /// Every field away from its default, so a field the decoder skips shows up.
    fileprivate static var everyFieldEdited: Adjustments {
        var a = Adjustments()
        a.exposure = 1
        a.warmth = 0.1
        a.tint = 0.2
        a.color = 0.3
        a.highlights = 0.4
        a.shadows = 0.5
        a.grain = 0.6
        a.halation = 0.7
        a.backing = .undercoat
        a.seed = 8
        a.whiteBalance = CameraWhiteBalance(temperature: 3200, tint: 9)
        a.stock = .tungsten
        a.ratingStops = -0.5
        a.highlightEnergyStops = 4
        a.scanToning = 0.9
        a.lightLeak = 0.4
        a.lightLeakVariation = 77
        a.colorMixer[.green] = .init(hue: 0.1, saturation: -0.2, luminance: 0.3)
        a.printMaterial = .paper
        a.framing.turnClockwise()
        a.framing.flip()
        a.framing.straightenDegrees = 2.5
        a.framing.crop = .init(centerX: 0.4, centerY: 0.6, width: 0.5, height: 0.3)
        a.process = .digicam
        return a
    }

    /// A name's grain seed is FNV-1a 32-bit mod 2^23: pinned, so the app's photos and sample prints keep their grain.
    @Test func grainSeedForANameIsPinned() {
        #expect(Adjustments.grainSeed(forName: "IMG_0001.DNG") == 4_219_395)
        #expect(Adjustments.grainSeed(forName: "Sample.heic") == 7_387_084)
        #expect(Adjustments.grainSeedCount == 1 << 23)
    }
}

/// Shuffle (MOV-150) always picks another variation inside the range.
struct LightLeakShuffleTests {
    @Test func shufflePicksAnotherVariationInRange() {
        var generator = SystemRandomNumberGenerator()
        var a = Adjustments()
        for _ in 0..<100 {
            let before = a.lightLeakVariation
            a.shuffleLightLeak(using: &generator)
            #expect(a.lightLeakVariation != before && Adjustments.lightLeakVariationRange.contains(a.lightLeakVariation))
        }
    }

    @Test func variationsOutsideTheRangeAreClamped() {
        var a = Adjustments()
        a.lightLeakVariation = -5
        #expect(a.clamped().lightLeakVariation == 0)
        a.lightLeakVariation = Int.max
        #expect(a.clamped().lightLeakVariation == Adjustments.lightLeakVariationRange.upperBound)
    }
}
