import Foundation

/// Status M (ISO 5-3:1995), APD (ST 2065-2:2020) and RP 180 tables, plus Academy S-2008-002 Annex C where present
/// (docs/CONSTANTS.md).
struct StandardsTables: Sendable, Equatable {
    static let statusMFile = "iso5-3-1995-status-m.csv"
    static let statusMSlopesFile = "iso5-3-1995-status-m.slopes.json"
    static let academyPrintingDensityFile = "st2065-2a-2020.csv"
    static let rp180File = "rp180-1999-table1.csv"
    static let files = [statusMFile, statusMSlopesFile, academyPrintingDensityFile, rp180File]
    /// Loaded only where present; the checks that need them skip otherwise.
    static let optionalFiles = [AcademyAnnexC.file]
    static let environmentVariable = "EMULSION_STANDARDS_DIR"
    static let siblingFolderName = "standards"
    /// ISO 5-3 Table 4 log10 spectral product at each channel's peak.
    static let statusMLogPeak = 5.0

    let statusM: SpectralResponsivities
    let academyPrintingDensity: SpectralResponsivities
    let rp180: SpectralResponsivities
    let academyAnnexC: AcademyAnnexC?
    let provenance: [StandardsManifest.Entry]

    static var defaultDirectory: URL {
        directory(
            flag: nil, environment: ProcessInfo.processInfo.environment[environmentVariable],
            referenceData: DigitizedStock.referenceDataDirectory)
    }

    static func directory(flag: URL?, environment: String?, referenceData: URL) -> URL {
        URL.resolve(
            flag: flag, environment: environment,
            fallback: referenceData.deletingLastPathComponent().appending(path: siblingFolderName, directoryHint: .isDirectory))
    }

    static func load(
        from directory: URL, manifest: StandardsManifest? = nil, grid: [Double] = SpectralResponsivities.grid
    ) throws(FitError) -> StandardsTables {
        let manifest = if let manifest { manifest } else { try StandardsManifest.bundled() }
        var texts: [String: String] = [:]
        var provenance: [StandardsManifest.Entry] = []
        for name in files {
            let (text, entry) = try manifest.verifiedText(name, in: directory)
            texts[name] = text.replacingOccurrences(of: "\r\n", with: "\n")
            provenance.append(entry)
        }
        let loadedAnnexC = try AcademyAnnexC.loadIfPresent(from: directory, manifest: manifest)
        if let loadedAnnexC { provenance.append(loadedAnnexC.provenance) }
        func path(_ name: String) -> String { directory.appending(path: name).path }
        return StandardsTables(
            statusM: try statusM(
                csv: texts[statusMFile] ?? "", slopesJSON: texts[statusMSlopesFile] ?? "", file: path(statusMFile), grid: grid),
            academyPrintingDensity: try academyPrintingDensity(
                csv: texts[academyPrintingDensityFile] ?? "", file: path(academyPrintingDensityFile), grid: grid),
            rp180: try rp180(csv: texts[rp180File] ?? "", file: path(rp180File), grid: grid),
            academyAnnexC: loadedAnnexC?.annexC, provenance: provenance)
    }

    /// Per channel, log10 slope per nm below and above the tabulated span.
    struct StatusMSlopes: Decodable, Sendable, Equatable {
        struct Pair: Decodable, Sendable, Equatable {
            let below: Double
            let above: Double
        }
        let red: Pair
        let green: Pair
        let blue: Pair
    }

    static func statusM(csv: String, slopesJSON: String, file: String, grid: [Double]) throws(FitError) -> SpectralResponsivities {
        let slopes: StatusMSlopes
        do {
            slopes = try JSONDecoder().decode(StatusMSlopes.self, from: Data(slopesJSON.utf8))
        } catch {
            throw .invalidTable(file: file, reason: "slopes: \(error)")
        }
        let curves = try DigitizedChart.parse(csv, acceptedHeaders: [["wavelength_nm", "blue", "green", "red"]], file: file)
        let pairs = [slopes.red, slopes.green, slopes.blue]
        let channels = zip(SpectralResponsivities.Channel.allCases, pairs).map { channel, pair in
            let curve = curves.first { $0.name == channel.rawValue } ?? DigitizedCurve(name: channel.rawValue, x: [], y: [])
            return curve.resampled(onto: grid, edge: .slopes(below: pair.below, above: pair.above)).map { pow(10, $0 - statusMLogPeak) }
        }
        return SpectralResponsivities(name: "Status M (ISO 5-3:1995)", wavelengths: grid, channels: channels)
    }

    /// The file has title rows before its ` nm,Red,Green,Blue` header.
    static func academyPrintingDensity(csv: String, file: String, grid: [Double]) throws(FitError) -> SpectralResponsivities {
        let header = ["nm", "Red", "Green", "Blue"]
        let lines = csv.split(separator: "\n", omittingEmptySubsequences: false)
        guard
            let headerLine = lines.firstIndex(where: { line in
                line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) } == header
            })
        else { throw .invalidTable(file: file, reason: "no \"\(header.joined(separator: ","))\" header row.") }
        let table = ([header.joined(separator: ",")] + lines[(headerLine + 1)...].map(String.init)).joined(separator: "\n")
        return try linear(table, header: header, name: "APD (SMPTE ST 2065-2:2020)", file: file, grid: grid)
    }

    static func rp180(csv: String, file: String, grid: [Double]) throws(FitError) -> SpectralResponsivities {
        try linear(
            csv, header: ["wavelength_nm", "red", "green", "blue"], name: "Printing density (SMPTE RP 180-1999)", file: file, grid: grid)
    }

    private static func linear(_ csv: String, header: [String], name: String, file: String, grid: [Double]) throws(FitError)
        -> SpectralResponsivities
    {
        let curves = try DigitizedChart.parse(csv, acceptedHeaders: [header], file: file)
        return SpectralResponsivities(name: name, wavelengths: grid, channels: curves.map { $0.resampled(onto: grid, edge: .zero) })
    }
}
