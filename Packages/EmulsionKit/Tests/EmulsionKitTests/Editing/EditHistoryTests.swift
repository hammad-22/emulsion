import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

@MainActor
struct EditHistoryTests {
    private let library = TestLibrary()

    private func open() async throws -> EditSession {
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        return EditSession(photo: photo, store: library.store)
    }

    @Test func undoAndRedoRestoreTheWholeEditAndLook() async throws {
        let session = try await open()
        defer { session.close() }
        let initial = session.adjustments
        #expect(!session.canUndo && !session.canRedo)
        var manual = initial
        manual.exposure = 1.25
        manual.whiteBalance = CameraWhiteBalance(temperature: 4100, tint: 4)
        manual.grain = 0.3
        session.adjustments = manual
        var settings = Adjustments()
        settings.warmth = 0.5
        settings.grain = 0.7
        let look = try Recipe(name: "Warm", adjustments: settings)
        session.apply(look)
        let styled = session.adjustments
        session.reset()
        let reset = session.adjustments
        #expect(session.canUndo && !session.canRedo)
        session.undo()
        #expect(session.adjustments == styled)
        #expect(session.appliedLook == look)
        session.undo()
        #expect(session.adjustments == manual)
        #expect(session.appliedLook == nil)
        session.undo()
        #expect(session.adjustments == initial)
        #expect(!session.canUndo && session.canRedo)
        session.redo()
        #expect(session.adjustments == manual)
        session.redo()
        #expect(session.adjustments == styled)
        #expect(session.appliedLook == look)
        session.redo()
        #expect(session.adjustments == reset)
        #expect(session.appliedLook == nil)
        #expect(!session.canRedo)
    }

    @Test func aDragAcrossSavesIsOneStepAndTwoDragsAreTwo() async throws {
        let session = try await open()
        defer { session.close() }
        let start = session.adjustments
        session.beginAdjustment()
        session.adjustments.exposure = 0.25
        session.save()
        session.adjustments.exposure = 1
        session.endAdjustment()
        let first = session.adjustments
        session.beginAdjustment()
        session.adjustments.exposure = 1.25
        session.adjustments.exposure = 2
        session.endAdjustment()
        session.undo()
        #expect(session.adjustments == first)
        session.undo()
        #expect(session.adjustments == start)
        #expect(!session.canUndo)
        session.redo()
        session.redo()
        #expect(session.adjustments.exposure == 2)
        #expect(!session.canRedo)
    }

    @Test func returningToTheStartPreservesRedoButANewEditDiscardsIt() async throws {
        let session = try await open()
        defer { session.close() }
        let start = session.adjustments
        session.adjustments.exposure = 1
        session.undo()
        session.beginAdjustment()
        session.adjustments.warmth = 0.25
        #expect(session.canUndo && !session.canRedo)
        session.adjustments = start
        #expect(!session.canUndo && session.canRedo)
        session.endAdjustment()
        session.reset()
        #expect(!session.canUndo && session.canRedo)
        session.adjustments.tint = 0.2
        #expect(!session.canRedo)
        session.redo()
        #expect(session.adjustments.tint == 0.2)
    }

    @Test func undoAutosavesAndCloseClearsBothStacks() async throws {
        let session = try await open()
        let first = session.adjustments
        session.adjustments.exposure = 1
        session.save()
        #expect(library.reopened().photos.first?.adjustments.exposure == 1)
        session.undo()
        let pending = try #require(session.pendingSave)
        await pending.value
        #expect(library.reopened().photos.first?.adjustments == first)
        session.redo()
        session.adjustments.warmth = 0.25
        session.undo()
        #expect(session.canUndo && session.canRedo)
        session.close()
        #expect(!session.canUndo && !session.canRedo)
        session.undo()
        let saved = try #require(library.reopened().photos.first)
        #expect(saved.adjustments.exposure == 1)
        #expect(saved.adjustments.warmth == first.warmth)
        #expect(session.adjustments == saved.adjustments)
    }

    @Test func aResetEndsAnActiveDragAndLateEndIsHarmless() async throws {
        let session = try await open()
        defer { session.close() }
        session.beginAdjustment()
        session.adjustments.exposure = 1
        session.adjustments.exposure = 2
        session.reset()
        session.endAdjustment()
        session.undo()
        #expect(session.adjustments.exposure == 2)
        session.undo()
        #expect(!session.canUndo)
        #expect(session.adjustments == session.photo.adjustments)
    }

    @Test func undoDuringADragRestoresTheStartAndLeavesOneRedo() async throws {
        let session = try await open()
        defer { session.close() }
        session.beginAdjustment()
        session.adjustments.exposure = 1
        session.adjustments.exposure = 2
        session.undo()
        session.endAdjustment()
        #expect(session.adjustments == session.photo.adjustments)
        #expect(!session.canUndo && session.canRedo)
        session.redo()
        #expect(session.adjustments.exposure == 2)
        #expect(!session.canRedo)
    }

    @Test func closingMidDragSavesTheLastValueWithoutCarryingHistory() async throws {
        let session = try await open()
        session.beginAdjustment()
        session.adjustments.exposure = 1
        session.close()
        session.endAdjustment()
        await session.editorAppeared()
        defer { session.close() }
        #expect(!session.canUndo && !session.canRedo)
        #expect(library.reopened().photos.first?.adjustments == session.adjustments)
    }

    @Test func onlyTheMostRecentHundredEditsAreKept() async throws {
        let session = try await open()
        defer { session.close() }
        for step in 1...101 { session.adjustments.exposure = Double(step) / 100 }
        for _ in 1...100 { session.undo() }
        #expect(session.adjustments.exposure == 0.01)
        #expect(!session.canUndo)
    }
}
