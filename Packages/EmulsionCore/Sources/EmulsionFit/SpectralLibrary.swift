import Foundation

/// One verified reflectance or illuminant spectrum on its library's grid.
struct SpectralSample: Sendable, Equatable {
    let entry: SpectralLibraryManifest.Entry
    let values: [Double]

    var id: String { entry.id }
    var kind: SpectralLibraryManifest.EntryKind { entry.kind }
}

/// Licence-checked, SHA-256-pinned local spectra (USGS v7 reflectances, owner-measured lamps; MOV-208), never committed.
struct SpectralLibrary: Sendable, Equatable {
    static let environmentVariable = "EMULSION_SPECTRAL_LIBRARY"
    static let siblingFolderName = "spectral-library"
    /// USGS v7 ASCII marks deleted channels (bad bands) with -1.23e34 (data release metadata, doi:10.5066/F7RR1WDJ).
    private static let usgsDeletedChannelThreshold = -1e30

    let grid: SpectralGrid
    let samples: [SpectralSample]

    var reflectances: [SpectralSample] { samples.filter { $0.kind == .reflectance } }
    var illuminants: [SpectralSample] { samples.filter { $0.kind == .illuminant } }

    func sample(id: String) -> SpectralSample? { samples.first { $0.id == id } }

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

    static func load(from directory: URL, grid: SpectralGrid = .standard) throws(FitError) -> SpectralLibrary {
        let manifest = try SpectralLibraryManifest.load(from: directory.appending(path: SpectralLibraryManifest.fileName))
        return try load(from: directory, manifest: manifest, grid: grid)
    }

    static func load(
        from directory: URL, manifest: SpectralLibraryManifest, grid: SpectralGrid = .standard
    ) throws(FitError) -> SpectralLibrary {
        try manifest.validateEntries(file: directory.appending(path: SpectralLibraryManifest.fileName).path)
        var samples: [SpectralSample] = []
        for entry in manifest.entries {
            let fileURL = directory.appending(path: entry.file)
            let text = try DigitizedStock.readVerifiedText(fileURL, sha256: entry.sha256)
            var wavelengthText: String?
            if let wavelengthFile = entry.wavelengthFile, let wavelengthSHA256 = entry.wavelengthSHA256 {
                wavelengthText = try DigitizedStock.readVerifiedText(directory.appending(path: wavelengthFile), sha256: wavelengthSHA256)
            }
            let values = try parseAndResample(
                text: text, wavelengthText: wavelengthText, unit: entry.wavelengthUnit ?? .nanometers, kind: entry.kind,
                grid: grid, file: fileURL.path)
            samples.append(SpectralSample(entry: entry, values: values))
        }
        return SpectralLibrary(grid: grid, samples: samples)
    }

    /// Reads (wavelength, value) rows, drops deleted channels, checks the range for `kind`, and resamples onto `grid`.
    static func parseAndResample(
        text: String, wavelengthText: String? = nil, unit: SpectralLibraryManifest.WavelengthUnit,
        kind: SpectralLibraryManifest.EntryKind, grid: SpectralGrid, file: String
    ) throws(FitError) -> [Double] {
        let unitScale = unit == .micrometers ? 1000.0 : 1.0
        let rows: [(wavelength: Double, value: Double)]
        if let wavelengthText {
            let wavelengths = try numericRows(wavelengthText, columns: 1, file: file).map { $0[0] }
            let values = try numericRows(text, columns: 1, file: file).map { $0[0] }
            guard wavelengths.count == values.count else {
                throw .invalidTable(file: file, reason: "\(values.count) values for \(wavelengths.count) wavelengths.")
            }
            rows = Array(zip(wavelengths, values))
        } else {
            rows = try numericRows(text, columns: 2, file: file).map { ($0[0], $0[1]) }
        }
        let kept = rows.filter { $0.wavelength > usgsDeletedChannelThreshold && $0.value > usgsDeletedChannelThreshold }
        let wavelengths = kept.map { $0.wavelength * unitScale }
        let values = kept.map(\.value)

        guard wavelengths.count >= 2 else {
            throw .invalidTable(file: file, reason: "fewer than 2 valid spectral samples.")
        }
        for i in 1..<wavelengths.count where wavelengths[i] <= wavelengths[i - 1] {
            throw .invalidTable(file: file, reason: "wavelengths are not strictly increasing near \(wavelengths[i]) nm.")
        }
        guard wavelengths[0] <= grid.startNanometers, wavelengths[wavelengths.count - 1] >= grid.endNanometers else {
            throw .invalidTable(
                file: file,
                reason: "wavelength span [\(wavelengths[0]), \(wavelengths[wavelengths.count - 1])] nm does not cover "
                    + "[\(grid.startNanometers), \(grid.endNanometers)] nm.")
        }
        switch kind {
        case .reflectance:
            if let bad = values.first(where: { $0 < 0 || $0 > 1 }) {
                throw .invalidTable(file: file, reason: "reflectance sample \(bad) is outside [0, 1].")
            }
            return DigitizedCurve(name: file, x: wavelengths, y: values).resampled(onto: grid.wavelengths, edge: .hold)
        case .illuminant:
            if let bad = values.first(where: { $0 < 0 }) {
                throw .invalidTable(file: file, reason: "illuminant SPD sample \(bad) is negative.")
            }
            return binAverages(wavelengths: wavelengths, values: values, onto: grid)
        }
    }

    /// Numeric rows split on commas, spaces or tabs; text rows before the first numeric row are headers.
    private static func numericRows(_ text: String, columns: Int, file: String) throws(FitError) -> [[Double]] {
        var rows: [[Double]] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let fields = trimmed.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" }).prefix(columns)
            let numbers = fields.compactMap { Double($0) }
            guard fields.count == columns, numbers.count == columns else {
                if rows.isEmpty { continue }
                throw .invalidTable(file: file, reason: "unparseable row \"\(trimmed)\".")
            }
            guard numbers.allSatisfy(\.isFinite) else {
                throw .invalidTable(file: file, reason: "non-finite value in row \"\(trimmed)\".")
            }
            rows.append(numbers)
        }
        return rows
    }

    /// Mean of the piecewise-linear SPD over each grid bin [λ − Δλ/2, λ + Δλ/2], clipped to the measured span,
    /// so narrow lines between grid points (the 589 nm sodium D-lines) keep their energy instead of being missed.
    private static func binAverages(wavelengths: [Double], values: [Double], onto grid: SpectralGrid) -> [Double] {
        let halfStep = 0.5 * grid.stepNanometers
        return grid.wavelengths.map { center in
            let binStart = center - halfStep
            let binEnd = center + halfStep
            var area = 0.0
            var covered = 0.0
            for i in 0..<(wavelengths.count - 1) {
                let x0 = wavelengths[i]
                let x1 = wavelengths[i + 1]
                if x1 <= binStart { continue }
                if x0 >= binEnd { break }
                let u = max(binStart, x0)
                let v = min(binEnd, x1)
                let slope = (values[i + 1] - values[i]) / (x1 - x0)
                let yu = values[i] + slope * (u - x0)
                let yv = values[i] + slope * (v - x0)
                area += 0.5 * (yu + yv) * (v - u)
                covered += v - u
            }
            return area / covered
        }
    }
}
