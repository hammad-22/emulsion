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

        var nanometersPerUnit: Double {
            switch self {
            case .nanometers: 1
            case .micrometers: 1000
            }
        }
    }

    struct PinnedFile: Decodable, Sendable, Equatable {
        let file: String
        let sha256: String
    }

    struct Entry: Decodable, Sendable, Equatable {
        let id: String
        /// Two columns (wavelength, value) per row, or one value per row when `wavelengths` is given.
        let file: String
        let sha256: String
        /// One wavelength per row, as USGS v7 ASCII ships them (e.g. `splib07a_Wavelengths_ASD_0.35-2.5_microns_2151_ch.txt`).
        let wavelengths: PinnedFile?
        let kind: EntryKind
        let source: String
        let license: String
        /// Stated for every entry: USGS v7 is public domain "for the most part" (ds1035 front matter) with no
        /// per-spectrum flag, so whoever adds an entry checks its source and records what they found.
        let copyrighted: Bool
        let wavelengthUnit: WavelengthUnit?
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
        if let problem = manifest.problem {
            throw .invalidManifest(file: url.path, reason: problem)
        }
        return manifest
    }

    private var problem: String? {
        var seenIDs: Set<String> = []
        for entry in entries {
            if entry.id.isEmpty { return "entry has an empty id." }
            if !seenIDs.insert(entry.id).inserted { return "duplicate entry id \"\(entry.id)\"." }
            if entry.copyrighted { return "entry \"\(entry.id)\" is marked copyrighted and cannot be loaded under MOV-94." }
            if AllowedLicense(rawValue: entry.license) == nil {
                let allowed = AllowedLicense.allCases.map(\.rawValue).joined(separator: ", ")
                return "entry \"\(entry.id)\" has unapproved license \"\(entry.license)\" (allowed: \(allowed))."
            }
        }
        return nil
    }
}
