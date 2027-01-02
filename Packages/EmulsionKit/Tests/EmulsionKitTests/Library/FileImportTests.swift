import Foundation
import Testing

@testable import EmulsionKit

@MainActor
struct FileImportTests {
    @Test func aBadFileIsNamedAndTheOthersStillImport() async throws {
        let library = TestLibrary()
        let folder = URL.temporaryDirectory.appending(path: "FileImportTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = ["first.jpg", "notes.jpg", "raw.dng", "missing.jpg"].map { folder.appending(path: $0) }
        try TestPhoto.jpeg.write(to: files[0])
        try Data("not a photo".utf8).write(to: files[1])
        try TestPhoto.anchoredRAW.write(to: files[2])

        let error = await #expect(throws: PhotoImportError.self) { try await library.store.add(contentsOf: files) }

        #expect(error?.failures.map(\.fileName) == ["notes.jpg", "missing.jpg"])
        #expect(error?.errorDescription?.hasPrefix("2 of 4 photos couldn't be imported.\nnotes.jpg: ") == true)
        #expect(library.store.photos.map(\.isRAW) == [true, false])
        #expect(FileManager.default.fileExists(atPath: files[0].path(percentEncoded: false)), "the user's file is only read")
    }

    @Test func inboxCopiesAreRemovedAndOtherFilesKept() async throws {
        let library = TestLibrary()
        let inbox = URL.temporaryDirectory.appending(path: "Inbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: inbox) }
        try TestPhoto.jpeg.write(to: inbox.appending(path: "photo.jpg"))
        try Data("not a photo".utf8).write(to: inbox.appending(path: "notes.jpg"))
        let outside = URL.temporaryDirectory.appending(path: "outside-\(UUID().uuidString).jpg")
        try TestPhoto.jpeg.write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        let files = ["photo.jpg", "notes.jpg"].map { inbox.appending(path: $0) } + [outside]

        await #expect(throws: PhotoImportError.self) { try await library.store.add(contentsOf: files, inbox: inbox) }

        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.path(percentEncoded: false)) == [])
        #expect(FileManager.default.fileExists(atPath: outside.path(percentEncoded: false)))
    }

    @Test func aCanceledImportKeepsItsInboxCopy() async throws {
        let library = TestLibrary()
        let inbox = URL.temporaryDirectory.appending(path: "Inbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: inbox) }
        let copy = inbox.appending(path: "photo.jpg")
        try TestPhoto.jpeg.write(to: copy)

        let task = Task { try await library.store.add(contentsOf: [copy], inbox: inbox) }
        task.cancel()
        try await task.value

        #expect(library.store.photos.isEmpty)
        #expect(FileManager.default.fileExists(atPath: copy.path(percentEncoded: false)))
    }

    @Test func anInboxCopyThatCannotBeReadStays() async throws {
        let library = TestLibrary()
        let inbox = URL.temporaryDirectory.appending(path: "Inbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        // A folder: reading it as a photo fails, but not because of its format.
        let unreadable = inbox.appending(path: "photo.jpg", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: inbox) }

        await #expect(throws: PhotoImportError.self) { try await library.store.add(contentsOf: [unreadable], inbox: inbox) }

        #expect(FileManager.default.fileExists(atPath: unreadable.path(percentEncoded: false)))
    }
}
