import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

@MainActor
struct ImportActivityTests {
    private let activity = ImportActivity()

    @Test func countsAcrossOverlappingImportsAndRunsThemInOrder() async throws {
        var seen: [String] = []
        let gate = AsyncStream<Void>.makeStream()
        let first = Task {
            try await activity.run([1, 2]) { item in
                if item == 1 { for await _ in gate.stream { break } }
                seen.append("first \(item)")
            }
        }
        while activity.total < 2 { await Task.yield() }
        let second = Task {
            try await activity.run([1]) { item in
                #expect(activity.finished == 2 && activity.total == 3)
                seen.append("second \(item)")
            }
        }
        while activity.total < 3 { await Task.yield() }
        #expect(activity.finished == 0)
        gate.continuation.yield()
        try await first.value
        try await second.value

        #expect(seen == ["first 1", "first 2", "second 1"])
        #expect(!activity.isActive)
        #expect(activity.imported == 3)
    }

    @Test func cancelKeepsWhatIsImportedAndReportsNothing() async throws {
        let library = TestLibrary()
        let imports = library.store.imports
        try await library.store.add([1, 2, 3]) { item in
            if item == 2 { imports.cancel() }
            return TestPhoto.jpeg
        }

        #expect(library.store.photos.count == 1)
        #expect(!imports.isActive && !imports.isCanceling)
        #expect(imports.imported == 1)

        try await library.store.add([1]) { _ in TestPhoto.jpeg }
        #expect(library.store.photos.count == 2, "a later import isn't canceled")
    }

    @Test func aBatchFromPhotosSaysHowManyFailed() async throws {
        let library = TestLibrary()
        let error = await #expect(throws: PhotoImportError.self) {
            try await library.store.add([true, false, false]) { isPhoto in isPhoto ? TestPhoto.jpeg : Data("not a photo".utf8) }
        }

        #expect(library.store.photos.count == 1)
        let reason = try #require(EmulsionError.unsupportedPhoto.errorDescription)
        #expect(error?.errorDescription == "2 of 3 photos couldn't be imported.\n\(reason)")
    }

    @Test func oneFailureReadsAsBefore() {
        #expect(PhotoImportError(failures: [.init(fileName: nil, reason: "Why")], total: 1).errorDescription == "Why")
        #expect(PhotoImportError(failures: [.init(fileName: "a.jpg", reason: "Why")], total: 9).errorDescription == "a.jpg: Why")
    }

    @Test func manyFailuresFitAnAlert() {
        let failures = (1...8).map { PhotoImportError.Failure(fileName: "\($0).jpg", reason: "Why") }
        let lines = PhotoImportError(failures: failures, total: 8).errorDescription?.split(separator: "\n")
        #expect(lines?.count == 7)
        #expect(lines?.last == "And 3 more.")
    }
}
