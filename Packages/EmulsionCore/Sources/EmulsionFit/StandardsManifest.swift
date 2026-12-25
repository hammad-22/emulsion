import Foundation

/// Committed provenance and digests of the local standards tables (MOV-94).
struct StandardsManifest: Codable, Sendable, Equatable {
    static let supportedFormatVersion = 1

    let formatVersion: Int
    let files: [Entry]

    struct Entry: Codable, Sendable, Equatable {
        let file: String
        let standard: String
        let edition: String
        let table: String
        let source: String
        let sha256: String
    }

    static var bundledURL: URL? {
        Bundle.module.url(forResource: "standards-manifest", withExtension: "json")
    }

    static func bundled() throws(FitError) -> StandardsManifest {
        guard let url = bundledURL else { throw .missingFile("standards-manifest.json in the EmulsionFit bundle") }
        let manifest: StandardsManifest
        do {
            manifest = try JSONDecoder().decode(StandardsManifest.self, from: DigitizedStock.read(url))
        } catch let error as FitError {
            throw error
        } catch {
            throw .invalidManifest(file: url.path, reason: String(describing: error))
        }
        guard manifest.formatVersion == supportedFormatVersion else {
            throw .invalidManifest(file: url.path, reason: "unsupported formatVersion \(manifest.formatVersion).")
        }
        return manifest
    }

    func entry(_ file: String) -> Entry? { files.first { $0.file == file } }

    /// `file` read from `directory` after checking it against its digest here.
    func verifiedText(_ file: String, in directory: URL) throws(FitError) -> (text: String, entry: Entry) {
        guard let entry = entry(file) else { throw .invalidManifest(file: "standards-manifest.json", reason: "no entry for \(file).") }
        return (try DigitizedStock.readVerifiedText(directory.appending(path: file), sha256: entry.sha256), entry)
    }
}
