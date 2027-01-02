import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

@MainActor
struct ImportActivityTests {
    private let activity = ImportActivity()

    @Test func countsAcrossOverlappingImportsAndRunsThemInOrder() async throws {
        var seen: [String] = []
        let gate = Gate()
        let first = Task {
            try await activity.run([1, 2]) { item in
                if item == 1 { await gate.wait() }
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
        gate.open()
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

    @Test func anImportStartedDuringACancelIsCountedAloneAndCanBeCanceled() async throws {
        let gate = Gate()
        let canceled = Task {
            try await activity.run(Array(1...10)) { item in
                if item == 2 { await gate.wait() }
            }
        }
        while activity.finished < 1 { await Task.yield() }
        activity.cancel()
        #expect(activity.isCanceling)

        var totals: [Int] = []
        let next = Task {
            try await activity.run([1, 2, 3]) { item in
                totals.append(activity.total)
                #expect(!activity.isCanceling)
                if item == 2 { activity.cancel() }
            }
        }
        while activity.total < 13 { await Task.yield() }
        gate.open()
        try await canceled.value
        try await next.value

        #expect(totals.count == 2, "canceled during its second photo")
        #expect(Set(totals) == [activity.finished + 1])
        #expect(!activity.isActive && !activity.isCanceling)
    }

    @Test func cancelAlsoStopsWaitingImports() async throws {
        let gate = Gate()
        let first = Task { try await activity.run([1]) { _ in await gate.wait() } }
        while activity.total < 1 { await Task.yield() }
        let waiting = Task { try await activity.run([1, 2]) { _ in Issue.record("imported after a cancel") } }
        while activity.total < 3 { await Task.yield() }
        activity.cancel()
        gate.open()
        try await first.value
        try await waiting.value
        #expect(!activity.isActive)
    }

    @Test func aFailureBeforeACancelIsStillReported() async throws {
        let error = await #expect(throws: PhotoImportError.self) {
            try await activity.run([1, 2, 3]) { item in
                if item == 2 { activity.cancel() }
                throw EmulsionError.unsupportedPhoto
            }
        }
        #expect(error?.failures.count == 1)
    }

    @Test func isSlowOnlyWhileALongImportRuns() async throws {
        #expect(!activity.isSlow)
        try await activity.run([1]) { _ in
            while !activity.isSlow { try await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(!activity.isSlow)
    }

    @Test func anImportEndingAsTheQuietTimeDoesIsNotSlow() async throws {
        let quietTime = Gate()
        var hasWaited = false
        let activity = ImportActivity {
            await quietTime.wait()
            hasWaited = true
        }
        try await activity.run([1]) { _ in await Task.yield() }
        quietTime.open()
        while !hasWaited { await Task.yield() }
        await Task.yield()

        #expect(!activity.isSlow)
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

/// Holds one import until opened, even through a cancel, as a slow download does.
@MainActor
private final class Gate {
    private var isOpen = false
    private var waiter: CheckedContinuation<Void, Never>?

    func wait() async {
        if !isOpen { await withCheckedContinuation { waiter = $0 } }
    }

    func open() {
        isOpen = true
        waiter?.resume()
        waiter = nil
    }
}
