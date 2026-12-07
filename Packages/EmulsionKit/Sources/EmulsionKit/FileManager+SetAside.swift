import Foundation

extension FileManager {
    /// Moves an unreadable `file` aside in its folder, as `<prefix><time>-<UUID>.<extension>`, so it is kept and never
    /// overwritten.
    package func setAside(_ file: URL, prefix: String) throws {
        let name = "\(prefix)\(Date.now.timeIntervalSince1970)-\(UUID().uuidString).\(file.pathExtension)"
        try moveItem(at: file, to: file.deletingLastPathComponent().appending(path: name))
    }
}
