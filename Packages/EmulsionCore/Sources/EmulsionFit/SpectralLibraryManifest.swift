import Foundation

/// Provenance, licence and SHA-256 of each local spectral dataset (USGS v7 reflectances, owner-measured lamps; MOV-208).
struct SpectralLibraryManifest: Decodable, Sendable, Equatable {
    static let supportedFormatVersion = 1
    static let fileName = "spectral-library-manifest.json"

    enum EntryKind: String, Decodable, Sendable, Equatable {
        /// Surface reflectance in [0, 1].
        case reflectance
        /// Emitted lamp SPD (non-negative relative power).
        case illuminant
    }

    /// Licences compatible with AGPL-3.0-only where the owner holds every right (MOV-94); anything else is refused.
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
        /// Two columns (wavelength, value) per row, or one value per row when `wavelengthFile` is given.
        let file: String
        let sha256: String
        /// One wavelength per row, as USGS v7 ASCII ships them (e.g. `splib07a_Wavelengths_ASD_0.35-2.5_microns_2151_ch.txt`).
        let wavelengthFile: String?
        let wavelengthSHA256: String?
        let kind: EntryKind
        let source: String
        let license: String
        /// Stated for every entry: USGS v7 is public domain "for the most part" (ds1035 front matter) with no
        /// per-spectrum flag, so whoever adds an entry checks its source and records what they found.
        let copyrighted: Bool
        let wavelengthUnit: WavelengthUnit?
        let notes: String?

        var verifiedLicense: AllowedLicense? { AllowedLicense(rawValue: license) }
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
            guard (entry.wavelengthFile == nil) == (entry.wavelengthSHA256 == nil) else {
                throw .invalidManifest(file: file, reason: "entry \"\(entry.id)\" needs both wavelengthFile and wavelengthSHA256.")
            }
            guard !entry.copyrighted else {
                throw .invalidManifest(
                    file: file, reason: "entry \"\(entry.id)\" is marked copyrighted and cannot be loaded under MOV-94.")
            }
            guard entry.verifiedLicense != nil else {
                let allowed = AllowedLicense.allCases.map(\.rawValue).joined(separator: ", ")
                throw .invalidManifest(
                    file: file, reason: "entry \"\(entry.id)\" has unapproved license \"\(entry.license)\" (allowed: \(allowed)).")
            }
        }
    }
}
