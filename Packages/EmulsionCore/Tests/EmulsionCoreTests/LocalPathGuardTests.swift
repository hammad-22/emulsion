import Foundation
import Testing

/// No file in the repo may name a path on someone's machine: a home folder or a temporary folder (owner rule: local
/// paths and internal details stay out of the public repo). Tools take such locations from an argument or an
/// environment variable. A home folder named `someone` is the placeholder tests may use.
struct LocalPathGuardTests {
    static let scannedFolders = ["Apps", "Packages", "Tools", "docs", ".github", ".agents"]
    static let scannedExtensions: Set<String> = ["swift", "py", "sh", "md", "json", "yml", "yaml", "metal", "h", "txt", "toml"]
    static let skippedFolders: Set<String> = [".build", "Goldens", "Scenes", "DerivedData", "node_modules"]
    static let allowedHome = "someone"

    /// The machine paths in `text`: a named home folder other than the placeholder, or a system temporary folder.
    static func localPaths(in text: String) throws -> [String] {
        let home = "/" + "Users" + #"/([A-Za-z0-9._-]+)/"#
        let temporary = ["/" + "private" + "/tmp/", "/" + "var" + "/folders/"]
        var found = temporary.filter(text.contains)
        for match in text.matches(of: try Regex(home)) {
            let name = String(text[match.range]).split(separator: "/").last.map(String.init) ?? ""
            if name != allowedHome { found.append(String(text[match.range])) }
        }
        return found
    }

    @Test func noFileNamesAPathOnSomeonesMachine() throws {
        var root = URL(fileURLWithPath: #filePath)
        while !FileManager.default.fileExists(atPath: root.appending(path: "LICENSE").path), root.path != "/" {
            root.deleteLastPathComponent()
        }
        try #require(root.path != "/", "repository root not found")
        var offenders = [String]()
        var scanned = 0
        for folder in Self.scannedFolders {
            let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                if Self.skippedFolders.contains(file.lastPathComponent) {
                    files?.skipDescendants()
                    continue
                }
                guard Self.scannedExtensions.contains(file.pathExtension),
                    let text = try? String(contentsOf: file, encoding: .utf8)
                else { continue }
                scanned += 1
                let paths = try Self.localPaths(in: text)
                if !paths.isEmpty { offenders.append("\(file.path.dropFirst(root.path.count + 1)): \(paths[0])") }
            }
        }
        #expect(scanned > 100, "the guard found only \(scanned) files to scan")
        #expect(offenders.isEmpty, "local paths in the repo: \(offenders.joined(separator: "; "))")
    }

    @Test func theGuardSeesHomeAndTemporaryFolders() throws {
        let home = "/" + "Users" + "/alex/Documents/x"
        #expect(try Self.localPaths(in: "open \(home)").count == 1)
        #expect(try Self.localPaths(in: "/" + "private" + "/tmp/render").count == 1)
        #expect(try Self.localPaths(in: "/" + "Users" + "/someone/Documents").isEmpty)
        #expect(try Self.localPaths(in: "~/Documents and $HOME/Documents").isEmpty)
    }
}
