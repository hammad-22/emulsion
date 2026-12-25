import Foundation

/// Measured Status M → APD transforms from Academy S-2008-002 Annex C, read from the local standards folder (MOV-217).
/// The Academy's terms forbid publishing the values: only their digest is committed (docs/CONSTANTS.md, "AcademyAnnexC").
struct AcademyAnnexC: Decodable, Sendable, Equatable {
    static let file = "s-2008-002-annex-c.json"
    static let supportedFormatVersion = 1

    /// APD_total = matrix · StatusM_total + offset, on total densities (base included).
    struct Transform: Decodable, Sendable, Equatable {
        let stock: String
        /// Rows: APD red, green, blue. Columns: Status M red, green, blue.
        let matrix: [[Double]]
        let offset: [Double]

        func printingDensity(statusM: [Double]) -> [Double] {
            zip(matrix, offset).map { row, offset in row.dot(statusM) + offset }
        }
    }

    let formatVersion: Int
    let transforms: [Transform]

    func transform(forStock stock: String) -> Transform? { transforms.first { $0.stock == stock } }

    /// Nil when the file isn't in `directory`; a file that is there must match the manifest's digest.
    static func loadIfPresent(from directory: URL, manifest: StandardsManifest) throws(FitError)
        -> (annexC: AcademyAnnexC, provenance: StandardsManifest.Entry)?
    {
        let url = directory.appending(path: file)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let (text, entry) = try manifest.verifiedText(file, in: directory)
        let annexC: AcademyAnnexC
        do {
            annexC = try JSONDecoder().decode(AcademyAnnexC.self, from: Data(text.utf8))
        } catch {
            throw .invalidTable(file: url.path, reason: String(describing: error))
        }
        try annexC.validate(file: url.path)
        return (annexC, entry)
    }

    private func validate(file: String) throws(FitError) {
        guard formatVersion == Self.supportedFormatVersion else {
            throw .invalidTable(file: file, reason: "unsupported formatVersion \(formatVersion).")
        }
        for transform in transforms {
            guard transform.matrix.count == 3, transform.matrix.allSatisfy({ $0.count == 3 }), transform.offset.count == 3 else {
                throw .invalidTable(file: file, reason: "\(transform.stock): matrix must be 3×3 and offset 3 values.")
            }
        }
    }
}
