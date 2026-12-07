import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit
@testable import EmulsionLab

@MainActor struct LabSidecarStoreTests {
    @Test func dataRoundTripsThroughItsFile() throws {
        let library = TestLibrary()
        let sidecar = LabSidecarStore(folder: library.folder)
        let id = UUID()
        sidecar.update(id) {
            $0.tuning = LabFixtures.tunedEdit.tuning
            $0.slots.save(LabFixtures.tunedEdit, to: .a)
            $0.holdMode = .withoutGrain
        }
        sidecar.record(LabFixtures.capture(), for: id)
        sidecar.flush()

        let reopened = LabSidecarStore(folder: library.folder)
        #expect(reopened.data(for: id) == sidecar.data(for: id))
        #expect(reopened.data(for: id).capture == LabFixtures.capture())
        #expect(reopened.data(for: UUID()) == LabPhotoData())
    }

    @Test func writesWaitForTheSaveDelay() async throws {
        let library = TestLibrary()
        let sidecar = LabSidecarStore(folder: library.folder, saveDelay: .milliseconds(20))
        sidecar.update(UUID()) { $0.holdMode = .withoutEffects }
        #expect(!FileManager.default.fileExists(atPath: sidecar.fileURL.path(percentEncoded: false)))
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: sidecar.fileURL.path(percentEncoded: false)) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: sidecar.fileURL.path(percentEncoded: false)))
    }

    @Test func aTuningThatNoLongerDecodesResetsOnlyItself() throws {
        let library = TestLibrary()
        let sidecar = LabSidecarStore(folder: library.folder)
        let id = UUID()
        sidecar.record(LabFixtures.capture(), for: id)
        sidecar.update(id) { $0.holdMode = .withoutGrain }
        sidecar.flush()
        var file = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: sidecar.fileURL)) as? [String: [String: Any]])
        file[id.uuidString]?["tuning"] = ["grain": ["cellScale": "large"]]
        try JSONSerialization.data(withJSONObject: file).write(to: sidecar.fileURL)

        let reopened = LabSidecarStore(folder: library.folder).data(for: id)
        #expect(reopened.tuning == .approved)
        #expect(reopened.capture == LabFixtures.capture() && reopened.holdMode == .withoutGrain)
    }

    @Test func aDebouncedWriteNeverReplacesALaterFlush() async throws {
        let library = TestLibrary()
        let sidecar = LabSidecarStore(folder: library.folder, saveDelay: .milliseconds(1))
        let id = UUID()
        for mode in [LabHoldMode.withoutEffects, .withoutHalation] {
            sidecar.update(id) { $0.holdMode = mode }
            try await Task.sleep(for: .milliseconds(5))
        }
        sidecar.update(id) { $0.holdMode = .withoutGrain }
        sidecar.flush()
        try await Task.sleep(for: .milliseconds(50))
        #expect(LabSidecarStore(folder: library.folder).data(for: id).holdMode == .withoutGrain)
    }

    @Test func aCorruptFileIsMovedAsideOnce() throws {
        let library = TestLibrary()
        try FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
        let file = library.folder.appending(path: LabFileName.sidecar)
        try Data("not json".utf8).write(to: file)

        let sidecar = LabSidecarStore(folder: library.folder)
        #expect(sidecar.photos.isEmpty)
        let aside = try FileManager.default.contentsOfDirectory(atPath: library.folder.path(percentEncoded: false))
            .filter { $0.hasPrefix(LabFileName.unreadableSidecarPrefix) }
        #expect(aside.count == 1)
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
        sidecar.update(UUID()) { $0.holdMode = .withoutHalation }
        sidecar.flush()
        #expect(LabSidecarStore(folder: library.folder).photos.count == 1)
    }

    /// A file that exists but can't be read is never replaced: the lab says so and writes nothing (as `PhotoStore`).
    @Test func anUnreadableFileIsNeverOverwritten() throws {
        let library = TestLibrary()
        let id = UUID()
        let saved = LabSidecarStore(folder: library.folder)
        saved.update(id) { $0.holdMode = .withoutGrain }
        saved.flush()
        let file = saved.fileURL
        let before = try Data(contentsOf: file)
        try FilePermissions.set(FilePermissions.none, at: file)
        defer { try? FilePermissions.set(FilePermissions.file, at: file) }

        let sidecar = LabSidecarStore(folder: library.folder)
        #expect(sidecar.lastError != nil)
        sidecar.update(UUID()) { $0.holdMode = .withoutHalation }
        sidecar.flush()
        #expect(sidecar.lastError != nil)
        try FilePermissions.set(FilePermissions.file, at: file)
        #expect(try Data(contentsOf: file) == before)
    }

    /// A corrupt file that can't be moved aside is kept as it is, and nothing is written over it.
    @Test func aCorruptFileThatCantBeMovedAsideIsKept() throws {
        let library = TestLibrary()
        try FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
        let file = library.folder.appending(path: LabFileName.sidecar)
        let corrupt = Data("not json".utf8)
        try corrupt.write(to: file)
        try FilePermissions.set(FilePermissions.readOnlyFolder, at: library.folder)
        defer { try? FilePermissions.set(FilePermissions.folder, at: library.folder) }

        let sidecar = LabSidecarStore(folder: library.folder)
        #expect(sidecar.lastError != nil)
        sidecar.update(UUID()) { $0.holdMode = .withoutHalation }
        sidecar.flush()
        try FilePermissions.set(FilePermissions.folder, at: library.folder)
        #expect(try Data(contentsOf: file) == corrupt)
    }

    @Test func removingAPhotoForgetsIt() {
        let library = TestLibrary()
        let sidecar = LabSidecarStore(folder: library.folder)
        let id = UUID()
        sidecar.record(LabFixtures.capture(), for: id)
        sidecar.remove(id)
        sidecar.flush()
        #expect(LabSidecarStore(folder: library.folder).photos.isEmpty)
    }

    @Test func pairMatesAreTheOtherFramesInOrder() {
        let library = TestLibrary()
        let sidecar = LabSidecarStore(folder: library.folder)
        let pair = UUID()
        let (first, second) = (UUID(), UUID())
        sidecar.record(LabFixtures.capture(pair: pair, index: 1, gap: 0.4), for: second)
        sidecar.record(LabFixtures.capture(pair: pair, index: 0), for: first)
        sidecar.record(LabFixtures.capture(pair: UUID(), index: 0), for: UUID())
        sidecar.record(LabFixtures.capture(), for: UUID())

        #expect(sidecar.pairMates(of: first) == [LabPairMate(id: second, index: 1, gapSeconds: 0.4)])
        #expect(sidecar.pairMates(of: second) == [LabPairMate(id: first, index: 0, gapSeconds: nil)])
        #expect(sidecar.pairMates(of: UUID()).isEmpty)
    }

    @Test func theCameraRecorderFillsTheSidecar() async throws {
        let library = TestLibrary()
        let sidecar = LabSidecarStore(folder: library.folder)
        let camera = library.camera()
        library.settings.captureFormat = .both
        camera.captureRecorder = { id, info in sidecar.record(info, for: id) }
        await camera.start()
        await camera.capture()
        let captures = camera.lastCaptures
        try #require(captures.count == 2)
        for capture in captures { #expect(sidecar.data(for: capture.photo.id).capture == capture.info) }
        #expect(sidecar.pairMates(of: captures[0].photo.id).map(\.id) == [captures[1].photo.id])
        #expect(sidecar.pairMates(of: captures[0].photo.id).first?.gapSeconds == captures[1].info.pair?.gapSeconds)
        await camera.stop()
    }

    @Test func labWritesLeaveTheLibraryIndexAlone() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let index = try Data(contentsOf: library.store.indexURL)
        let sidecar = LabSidecarStore(library: library.store)
        sidecar.update(photo.id) { $0.tuning = LabFixtures.tunedEdit.tuning }
        sidecar.record(LabFixtures.capture(), for: photo.id)
        sidecar.flush()

        #expect(try Data(contentsOf: library.store.indexURL) == index)
        let reopened = library.reopened()
        #expect(reopened.photos == library.store.photos && reopened.lastError == nil, "the sidecar is never taken for an original")
    }
}
