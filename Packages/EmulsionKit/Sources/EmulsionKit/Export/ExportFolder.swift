import Foundation

/// Files handed to the share sheet, in the temporary folder. Nothing reports when a share has finished reading its file,
/// so old ones go when the next is written.
enum ExportFolder {
    private static let prefix = "EmulsionExport-"
    /// Longer than any share takes to read its file.
    static let lifetime: Duration = .seconds(60 * 60)

    /// Off the main actor: a full-size photo is several megabytes.
    @concurrent static func write(_ data: Data, named name: String, in parent: URL = .temporaryDirectory) async throws -> URL {
        removeOld(in: parent)
        // A folder per file, so an export never replaces one a share is still reading.
        let folder = parent.appending(path: "\(prefix)\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func removeOld(in parent: URL) {
        let contents = try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.contentModificationDateKey])
        let oldest = Date.now.addingTimeInterval(-TimeInterval(lifetime.components.seconds))
        for folder in contents ?? [] where folder.lastPathComponent.hasPrefix(prefix) {
            guard let modified = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                modified < oldest
            else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
