import Foundation

/// Provenance, licence, and SHA-256 manifest for local spectral datasets (USGS v7 reflectances and owner-measured lamps, MOV-208).
struct SpectralLibraryManifest: Decodable, Sendable, Equatable {
    static let supportedFormatVersion = 1
    static let fileName = "spectral-library-manifest.json"

    enum EntryKind: String, Decodable, Sendable, Equatable {
        /// Surface reflectance in [0, 1], e.g. USGS Spectral Library v7 Public Domain entries.
        case reflectance
        /// Emitted lamp SPD (non-negative relative power), e.g. owner-measured LED, CFL, sodium, neon.
        case illuminant
    }

    /// Strict licence allowlist compatible with AGPL-3.0-only (MOV-94); copyleft (CC BY-SA), NC, ND, and proprietary datasets are refused.
    enum AllowedLicense: String, CaseIterable, Sendable, Equatable {
        case publicDomain = "public-domain"
        case cc0 = "CC0-1.0"
        case ownerMeasured = "owner-measured"
    }

    enum WavelengthUnit: String, Decodable, Sendable, Equatable {
        case nanometers = "nm"
        case micrometers = "um"
    }

    struct Entry: Decodable, Sendable, Equatable {
        let id: String
        let file: String
        let kind: EntryKind
        let source: String
        let license: String
        /// USGS Spectral Library v7 (`ds1035.pdf`) flags a small subset of spectra as copyrighted; those must be refused.
        let copyrighted: Bool?
        let sha256: String
        let wavelengthUnit: WavelengthUnit?
        let notes: String?

        var verifiedLicense: AllowedLicense? {
            AllowedLicense(rawValue: license)
        }
    }

    let formatVersion: Int
    let entries: [Entry]

    static func load(from url: URL) throws(FitError) -> SpectralLibraryManifest {
        let data = try DigitizedStock.read(url)
        let manifest: SpectralLibraryManifest
        do {
            manifest = try JSONDecoder().decode(SpectralLibraryManifest.self, from: data)
        } catch {
            throw .invalidManifest(file: url.path, reason: String(describing: error))
        }
        guard manifest.formatVersion == supportedFormatVersion else {
            throw .invalidManifest(file: url.path, reason: "unsupported formatVersion \(manifest.formatVersion).")
        }
        try manifest.validateEntries(file: url.path)
        return manifest
    }

    func validateEntries(file: String) throws(FitError) {
        var seenIDs: Set<String> = []
        for entry in entries {
            guard !entry.id.isEmpty else {
                throw .invalidManifest(file: file, reason: "entry has an empty id.")
            }
            guard seenIDs.insert(entry.id).inserted else {
                throw .invalidManifest(file: file, reason: "duplicate entry id \"\(entry.id)\".")
            }
            guard entry.copyrighted != true else {
                throw .invalidManifest(
                    file: file,
                    reason: "entry \"\(entry.id)\" is marked copyrighted and cannot be loaded under MOV-94."
                )
            }
            guard entry.verifiedLicense != nil else {
                let allowed = AllowedLicense.allCases.map(\.rawValue).joined(separator: ", ")
                throw .invalidManifest(
                    file: file,
                    reason: "entry \"\(entry.id)\" has unapproved license \"\(entry.license)\" (allowed: \(allowed))."
                )
            }
        }
    }
}
