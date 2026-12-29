import CoreGraphics
import EmulsionCore
import Foundation
import ImageIO
import Observation
import Synchronization
import Testing

@testable import EmulsionKit
@testable import EmulsionLab

@MainActor struct LabSessionTests {
    private func session(_ library: TestLibrary) async throws -> (LabSession, LabSidecarStore) {
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let sidecar = LabSidecarStore(folder: library.folder)
        return (LabSession(photo: photo, store: library.store, sidecar: sidecar), sidecar)
    }

    @Test func theEditGoesToTheLibraryAndTheTuningToTheSidecar() async throws {
        let library = TestLibrary()
        let (session, sidecar) = try await session(library)
        let recipe = try #require(CuratedLooks.recipes.first).encoded()
        var edit = session.edit
        edit.adjustments.grain = 0.8
        edit.tuning.grain.cellScale = 2
        session.edit = edit
        session.close()

        let photo = try #require(library.store.photo(session.photo.id))
        #expect(photo.adjustments.grain == 0.8)
        #expect(sidecar.data(for: photo.id).tuning.grain.cellScale == 2)
        let index = try String(contentsOf: library.store.indexURL, encoding: .utf8)
        #expect(!index.contains("cellScale") && !index.contains("tuning"), "no lab data in the library index")
        #expect(try #require(CuratedLooks.recipes.first).encoded() == recipe)

        let reopened = LabSession(photo: photo, store: library.store, sidecar: LabSidecarStore(folder: library.folder))
        #expect(reopened.edit == edit)
        reopened.close()
    }

    @Test func onlyTuningChangesLeaveTheIndexUntouched() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        let index = try Data(contentsOf: library.store.indexURL)
        session.reseed()
        session.holdMode = .withoutEffects
        session.save(to: .a)
        session.close()
        #expect(try Data(contentsOf: library.store.indexURL) == index)
    }

    @Test func resetReseedShuffleAndLooks() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        let nightGlow = try Self.nightGlow()
        session.apply(nightGlow)
        #expect(session.look == nightGlow && session.edit.adjustments.halation == nightGlow.adjustments.halation)

        var edit = session.edit
        edit.adjustments.halation = 0.1
        edit.tuning.halation.returnGainStops = 1
        session.edit = edit
        session.resetToApproved(.halation)
        #expect(session.edit.adjustments.halation == nightGlow.adjustments.halation)
        #expect(session.edit.tuning.isApproved)

        session.reseed()
        #expect(session.edit.tuning.grain.seedOffset == 1)
        let variation = session.edit.adjustments.lightLeakVariation
        session.shuffleLeak()
        #expect(session.edit.adjustments.lightLeakVariation != variation)
        #expect(session.readoutText.contains("look: Night Glow"))
        #expect(session.copyableReadout().hasPrefix(session.readoutText) && session.copyableReadout().contains("settings: {"))
        session.close()
    }

    @Test func holdingAndTheRenderValue() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        #expect(session.render.isStandard, "a fresh photo renders as the main app's")
        #expect(session.render.comparison == nil, "holding shows the original")
        session.holdMode = .withoutGrain
        #expect(session.render.comparison?.adjustments.grain == 0)
        var edit = session.edit
        edit.tuning.grain.colorHint = 0.3
        session.edit = edit
        #expect(session.render.tuning == edit.tuning)
        session.close()
    }

    @Test func theRenderCarriesEveryViewAndHoldMode() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        session.edit = LabFixtures.tunedEdit
        session.viewGainStops = 2.5
        for view in LabViewMode.allCases {
            session.viewMode = view
            #expect(session.render.isolating == view.isolatedEffect, "\(view)")
            #expect(session.render.isolationGainStops == 2.5)
            #expect(session.render.tuning == session.edit.tuning)
        }
        for holdMode in LabHoldMode.allCases {
            session.holdMode = holdMode
            let held = holdMode.edit(holding: session.edit)
            #expect(session.render.comparison?.adjustments == held?.adjustments, "\(holdMode)")
            #expect(session.render.comparison?.tuning == held?.tuning, "\(holdMode)")
            #expect((session.render.comparison == nil) == (holdMode == .original), "\(holdMode)")
        }
        session.close()
    }

    @Test func slotsSwitchKeepingTheSeed() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        let seed = session.edit.adjustments.seed
        session.save(to: .a)
        var edit = session.edit
        edit.adjustments.grain = 0.9
        edit.tuning.grain.cellScale = 2
        session.edit = edit
        session.save(to: .b)
        session.toggleSlot()
        #expect(session.slots.active == .a && session.edit.adjustments.grain != 0.9 && session.edit.tuning.isApproved)
        session.toggleSlot()
        #expect(session.edit.adjustments.grain == 0.9 && session.edit.adjustments.seed == seed)
        session.close()
    }

    @Test func theShowingSlotFollowsTheEditNotTheLastSave() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        #expect(session.showingSlot == nil)
        session.save(to: .a)
        #expect(session.showingSlot == .a)
        var edit = session.edit
        edit.adjustments.grain = 0.9
        session.edit = edit
        #expect(session.slots.active == .a, "the last slot saved")
        #expect(session.showingSlot == nil, "the edit has moved away from A")
        session.save(to: .b)
        #expect(session.showingSlot == .b)
        session.toggleSlot()
        #expect(session.showingSlot == .a)
        session.close()
    }

    @Test func aDigicamEditHasNoGroups() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        #expect(session.groups == LabControlGroup.allCases)
        let digicam = try #require(CuratedLooks.recipes.first { $0.adjustments.process == .digicam })
        session.apply(digicam)
        #expect(session.groups.isEmpty)
        session.close()
    }

    @Test func aDigicamEditRendersWholeInAOneEffectView() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        session.viewMode = .grainOnly
        #expect(session.render.isolating == .grain)
        let digicam = try #require(CuratedLooks.recipes.first { $0.adjustments.process == .digicam })
        session.apply(digicam)
        #expect(session.render.isolating == nil)
        #expect(session.viewMode == .grainOnly, "kept for when the edit is film again")
        session.close()
    }

    @Test func exportingWithSettings() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let log = LabMeasurementLog(folder: library.folder)
        let session = LabSession(
            photo: photo, store: library.store, sidecar: LabSidecarStore(folder: library.folder), measurements: LabMeasurements(log: log))
        var edit = session.edit
        edit.tuning.grain.cellScale = 1.5
        session.edit = edit

        let (image, settings) = try #require(try await session.exportWithSettings(format: .jpeg))
        let file = try LabSettingsFile.decode(settings)
        #expect(file.edit == session.edit)
        #expect(LabFixtures.exifUserComment(image) == file.exifComment())
        let source = try #require(CGImageSourceCreateWithData(image as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect(await log.entries().map(\.kind) == [.export])
        session.close()
    }

    /// An export whose edit changed while it rendered is dropped: its image and settings no longer describe the photo.
    @Test func anExportOfAnEditThatChangedMeanwhileReturnsNothing() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        defer { session.close() }
        let (rendered, arrive) = AsyncStream<Void>.makeStream()
        let (released, release) = AsyncStream<Void>.makeStream()
        session.exportGate = {
            arrive.yield()
            for await _ in released { break }
        }
        let export = Task { try await session.exportWithSettings(format: .jpeg) }
        for await _ in rendered { break }
        session.edit.adjustments.grain = 0.9
        release.yield()
        #expect(try await export.value == nil)
    }

    @Test func anInjectedEditorIsTheOneEditedAndStaysOpen() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let editor = EditSession(photo: photo, store: library.store)
        let session = LabSession(editor: editor, store: library.store, sidecar: LabSidecarStore(folder: library.folder))
        #expect(session.editor === editor)

        let observed = Mutex(false)
        withObservationTracking {
            _ = editor.adjustments
        } onChange: {
            observed.withLock { $0 = true }
        }
        session.edit.adjustments.grain = 0.8
        #expect(editor.adjustments.grain == 0.8 && observed.withLock { $0 })

        editor.adjustments.halation = 0.1
        #expect(session.edit.adjustments.halation == 0.1, "the lab sees the editor's own edits")
        let nightGlow = try Self.nightGlow()
        editor.apply(nightGlow)
        #expect(session.edit.adjustments == editor.adjustments)

        session.close()
        #expect(library.renderService.openPhotoURL == editor.url, "the screen's editor stays open")
        editor.adjustments.warmth = 0.3
        editor.save()
        #expect(library.store.photo(photo.id)?.adjustments.warmth == 0.3)
        editor.close()
        #expect(library.renderService.openPhotoURL == nil)
    }

    private static let nightGlowID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")

    private static func nightGlow() throws -> Recipe {
        let id = try #require(nightGlowID)
        return try #require(LabLooks.recipes.first { $0.id == id })
    }

    @Test func nightGlowLampEnergyRestsAtTheLooksValue() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        let nightGlow = try Self.nightGlow()
        session.editor.apply(nightGlow)
        let energy = nightGlow.adjustments.highlightEnergyStops
        #expect(energy > 0)

        let lamp = try #require(session.controls(for: .halation).first { $0.id == "halation.highlightEnergy" })
        #expect(lamp.neutral(in: session.edit) == energy)
        #expect(session.reference.adjustments.highlightEnergyStops == energy)
        let greenShare = try #require(session.controls(for: .halation).first { $0.id == "halation.greenShare" })
        #expect(greenShare.neutral(in: session.edit) == session.edit.adjustments.halationGreenShare, "rests at the stock's own")

        session.edit.adjustments.highlightEnergyStops = 2
        session.resetToApproved(.halation)
        #expect(session.edit.adjustments.highlightEnergyStops == energy)
        #expect(session.edit.adjustments.usesClippedHighlightEstimate)
        session.close()
    }

    @Test func aLookAppliedInTheEditorIsTheLabsLook() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        let nightGlow = try Self.nightGlow()
        session.editor.apply(nightGlow)
        #expect(session.look == nightGlow)
        session.edit.adjustments.grain = 0.9
        #expect(session.look == nightGlow, "the applied look, though the edit no longer matches it")

        session.editor.reset()
        let defaultLook = try #require(CuratedLooks.recipes.first { $0.matches(session.editor.adjustments) })
        #expect(session.look == defaultLook)
        session.close()
    }

    @Test func theLookIsObservedWhenTheEditorAppliesOne() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        let observed = Mutex(false)
        withObservationTracking {
            _ = session.look
        } onChange: {
            observed.withLock { $0 = true }
        }
        session.editor.apply(try Self.nightGlow())
        #expect(observed.withLock { $0 })
        session.close()
    }

    @Test func theRememberedLookSurvivesReopeningATweakedPhoto() async throws {
        let library = TestLibrary()
        let (session, sidecar) = try await session(library)
        let nightGlow = try Self.nightGlow()
        session.apply(nightGlow)
        session.edit.adjustments.grain = 0.9
        session.close()

        let photo = try #require(library.store.photo(session.photo.id))
        let reopened = LabSession(photo: photo, store: library.store, sidecar: sidecar)
        #expect(!nightGlow.matches(reopened.edit.adjustments))
        #expect(reopened.look == nightGlow)
        #expect(reopened.reference.adjustments.halation == nightGlow.adjustments.halation)
        reopened.close()
    }

    /// The lab look seeded into the recipe store is a copy with a new ID; applied from there, it is still remembered as
    /// the lab's look.
    @Test func aSeededCopyOfALabLookIsRememberedAsThatLook() async throws {
        let library = TestLibrary()
        let (session, sidecar) = try await session(library)
        let provisional = try #require(LabLooks.recipes.first(where: LabLooks.isProvisional))
        let seeded = try Recipe(name: provisional.name, adjustments: provisional.adjustments)
        session.apply(seeded)
        #expect(session.look?.id == provisional.id)
        session.edit.adjustments.grain = 0.9
        session.close()

        let photo = try #require(library.store.photo(session.photo.id))
        let reopened = LabSession(photo: photo, store: library.store, sidecar: sidecar)
        #expect(reopened.look?.id == provisional.id)
        #expect(reopened.reference.adjustments.halation == provisional.adjustments.halation)
        reopened.close()
    }

    /// A saved look of the same name but other values isn't taken for the lab's.
    @Test func aRenamedLookWithOtherValuesStaysItself() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        let provisional = try #require(LabLooks.recipes.first(where: LabLooks.isProvisional))
        var other = provisional.adjustments
        other.grain = 0.7
        let lookalike = try Recipe(name: provisional.name, adjustments: other)
        session.apply(lookalike)
        #expect(session.look?.id == lookalike.id)
        session.close()
    }

    /// The editor's Save to Photos develops with the lab's tuning while the lab is open, from the sidecar's on opening;
    /// a screen's own editor goes back to approved when the lab closes.
    @Test func saveToPhotosFollowsTheLabsTuning() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let sidecar = LabSidecarStore(folder: library.folder)
        sidecar.update(photo.id) { $0.tuning = LabFixtures.tunedEdit.tuning }
        let editor = EditSession(photo: photo, store: library.store)
        let session = LabSession(editor: editor, store: library.store, sidecar: sidecar)
        #expect(editor.exportTuning == LabFixtures.tunedEdit.tuning)

        session.edit.tuning.grain.cellScale = 3
        #expect(editor.exportTuning == session.tuning && editor.exportTuning.grain.cellScale == 3)
        session.close()
        #expect(editor.exportTuning == .approved)
        editor.close()
    }

    @Test func aDeletedPairMateIsForgotten() async throws {
        let library = TestLibrary()
        let first = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let second = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let sidecar = LabSidecarStore(folder: library.folder)
        let pair = UUID()
        sidecar.record(LabFixtures.capture(pair: pair, index: 0), for: first.id)
        sidecar.record(LabFixtures.capture(pair: pair, index: 1, gap: 0.2), for: second.id)
        let before = LabSession(photo: second, store: library.store, sidecar: sidecar)
        #expect(before.pairMates.map(\.id) == [first.id])
        before.close()

        await library.store.delete(first.id)
        let after = LabSession(photo: second, store: library.store, sidecar: sidecar)
        #expect(after.pairMates.isEmpty)
        #expect(sidecar.photos[first.id] == nil)
        #expect(sidecar.photos[second.id] != nil)
        after.close()
    }

    @Test func anOwnedEditorClosesWithTheSession() async throws {
        let library = TestLibrary()
        let (session, _) = try await session(library)
        #expect(library.renderService.openPhotoURL == session.url)
        session.close()
        #expect(library.renderService.openPhotoURL == nil)
    }
}
