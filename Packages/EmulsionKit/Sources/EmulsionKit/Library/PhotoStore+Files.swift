import EmulsionCore
import Foundation

extension PhotoStore {
    /// Imports photos that `load` reads one at a time. Throws at the end if any failed.
    public func add<Item: Sendable>(_ items: [Item], load: @escaping @MainActor (Item) async throws -> Data) async throws {
        try await imports.run(items) { try await self.add(load($0)) }
    }

    /// Imports files the user picked or opened. Throws at the end, naming the files that failed.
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
        try await imports.run(files, name: \.lastPathComponent) { file in
            do {
                try await self.add(Self.read(file))
            } catch EmulsionError.unsupportedPhoto {
                removeInboxCopy(file)
                throw EmulsionError.unsupportedPhoto
            }
            removeInboxCopy(file)
        }
    }

    /// Coordinated, so a file still in iCloud is downloaded first.
    @concurrent private static func read(_ file: URL) async throws -> Data {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        // Safe: `cancel()` is the one call documented for use from another thread.
        nonisolated(unsafe) let coordinator = NSFileCoordinator()
        return try await withTaskCancellationHandler {
            var coordinationError: NSError?
            var result: Result<Data, any Error>?
            coordinator.coordinate(readingItemAt: file, error: &coordinationError) { url in
                result = Result { try Data(contentsOf: url) }
            }
            try Task.checkCancellation()
            if let coordinationError { throw coordinationError }
            guard let result else { throw CocoaError(.fileReadUnknown) }
            return try result.get()
        } onCancel: {
            coordinator.cancel()
        }
    }
}
