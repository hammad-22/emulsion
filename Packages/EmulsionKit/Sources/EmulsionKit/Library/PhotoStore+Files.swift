import EmulsionCore
import Foundation

/// The files that couldn't be imported; the others were.
struct FileImportError: LocalizedError {
    struct Failure {
        let fileName: String
        let reason: String
    }

    let failures: [Failure]

    var errorDescription: String? {
        failures.map { "\($0.fileName): \($0.reason)" }.joined(separator: "\n")
    }
}

extension PhotoStore {
    /// Imports files the user picked or opened. Throws at the end, naming each file that failed.
    public func add(contentsOf files: [URL]) async throws {
        #if os(iOS)
            try await add(contentsOf: files, inbox: .documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory))
        #else
            try await add(contentsOf: files, inbox: nil)
        #endif
    }

    /// iOS hands over some shared files, such as from AirDrop, as a copy in the app's `inbox` and never removes it.
    /// A copy that couldn't be read or saved stays: it may be the only one the user has.
    /// Nil on the Mac, where that folder would be the user's own.
    func add(contentsOf files: [URL], inbox: URL?) async throws {
        func removeInboxCopy(_ file: URL) {
            guard let inbox, file.deletingLastPathComponent().resolvingSymlinksInPath() == inbox.resolvingSymlinksInPath() else { return }
            try? FileManager.default.removeItem(at: file)
        }
        var failures: [FileImportError.Failure] = []
        for file in files {
            do {
                try await add(Self.read(file))
                removeInboxCopy(file)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append(.init(fileName: file.lastPathComponent, reason: error.localizedDescription))
                if error as? EmulsionError == .unsupportedPhoto { removeInboxCopy(file) }
            }
        }
        if !failures.isEmpty { throw FileImportError(failures: failures) }
    }

    /// Coordinated, so a file still in iCloud is downloaded first.
    @concurrent private static func read(_ file: URL) async throws -> Data {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Data, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: file, error: &coordinationError) { url in
            result = Result { try Data(contentsOf: url) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}
