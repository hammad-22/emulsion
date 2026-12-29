import EmulsionCore
import Testing

@testable import EmulsionKit

@MainActor struct StampTests {
    @Test func groupsAreIndependentAndTogetherMatchTheWholeRecipe() async throws {
        let library = TestLibrary()
        let session = EditSession(photo: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"), store: library.store)
        defer { session.close() }
        session.adjustments.exposure = -1
        session.adjustments.whiteBalance = CameraWhiteBalance(temperature: 4500, tint: 5)
        let original = session.adjustments
        var source = Adjustments()
        source.exposure = 1
        source.warmth = 0.5
        source.colorMixer[.blue].hue = 0.4
        source.stock = .tungsten
        source.printMaterial = .paper
        source.grain = 0.6
        source.lightLeak = 0.5
        source.lightLeakVariation = 1
        source.ratingStops = 1
        let recipe = try Recipe(name: "Evening", adjustments: source)
        session.stamp(recipe, groups: [])
        #expect(session.adjustments == original)
        session.stamp(recipe, groups: [.color])
        var expected = original
        expected.warmth = source.warmth
        expected.colorMixer = source.colorMixer
        #expect(session.adjustments == expected)
        session.stamp(recipe, groups: [.texture, .film])
        #expect(session.adjustments.exposure == -1)
        session.stamp(recipe, groups: [.light])
        #expect(session.adjustments == recipe.applying(to: original))
    }

    @Test func stampingAnotherProcessMovesUntouchedTextureToItsDefaults() async throws {
        let library = TestLibrary()
        let session = EditSession(photo: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"), store: library.store)
        defer { session.close() }
        session.stamp(try Recipe(name: "Digicam", adjustments: .defaults(for: .digicam)), groups: [.film])
        #expect(session.adjustments.process == .digicam)
        #expect(session.adjustments.grain == Adjustments.defaults(for: .digicam).grain)
    }
}
