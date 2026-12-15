import Foundation

/// One verified reflectance or illuminant spectrum resampled onto a uniform `SpectralGrid`.
struct SpectralSample: Sendable, Equatable {
    let id: String
    let kind: SpectralLibraryManifest.EntryKind
    let grid: SpectralGrid
    let values: [Double]
    let provenance: SpectralLibraryManifest.Entry
}

/// SHA-256-pinned, licence-checked local loader for Public Domain USGS v7 reflectances and owner-measured lamp SPDs (MOV-208).
struct SpectralLibrary: Sendable, Equatable {
    static let environmentVariable = "EMULSION_SPECTRAL_LIBRARY"
    static let siblingFolderName = "spectral-library"
    /// USGS Spectral Library v7 marks deleted/unmeasured channels with -1.23e34.
    private static let usgsDeletedChannelThreshold = -1e30

    let samples: [SpectralSample]

    var reflectances: [SpectralSample] { samples.filter { $0.kind == .reflectance } }
    var illuminants: [SpectralSample] { samples.filter { $0.kind == .illuminant } }

    func sample(id: String) -> SpectralSample? {
        samples.first { $0.id == id }
    }

    static var defaultDirectory: URL {
        directory(
            flag: nil,
            environment: ProcessInfo.processInfo.environment[environmentVariable],
            referenceData: DigitizedStock.referenceDataDirectory
        )
    }

    static func directory(flag: URL?, environment: String?, referenceData: URL) -> URL {
        URL.resolve(
            flag: flag,
            environment: environment,
            fallback: referenceData.deletingLastPathComponent().appending(path: siblingFolderName, directoryHint: .isDirectory)
        )
    }

    static func load(from directory: URL, grid: SpectralGrid = .standard) throws(FitError) -> SpectralLibrary {
        let manifestURL = directory.appending(path: SpectralLibraryManifest.fileName)
        let manifest = try SpectralLibraryManifest.load(from: manifestURL)
        return try load(from: directory, manifest: manifest, grid: grid)
    }

    static func load(
        from directory: URL,
        manifest: SpectralLibraryManifest,
        grid: SpectralGrid = .standard
    ) throws(FitError) -> SpectralLibrary {
        try manifest.validateEntries(file: directory.appending(path: SpectralLibraryManifest.fileName).path)
        var loaded: [SpectralSample] = []
        for entry in manifest.entries {
            let fileURL = directory.appending(path: entry.file)
            let text = try DigitizedStock.readVerifiedText(fileURL, sha256: entry.sha256)
            let values = try parseAndResample(
                text: text,
                unit: entry.wavelengthUnit ?? .nanometers,
                kind: entry.kind,
                grid: grid,
                file: fileURL.path
            )
            loaded.append(SpectralSample(id: entry.id, kind: entry.kind, grid: grid, values: values, provenance: entry))
        }
        return SpectralLibrary(samples: loaded)
    }

    /// Parses two-column CSV or whitespace-delimited ASCII (including USGS v7 µm tables with -1.23e34 sentinels)
    /// and linearly resamples onto `grid`.
    static func parseAndResample(
        text: String,
        unit: SpectralLibraryManifest.WavelengthUnit,
        kind: SpectralLibraryManifest.EntryKind,
        grid: SpectralGrid,
        file: String
    ) throws(FitError) -> [Double] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: true)
        var wavelengths: [Double] = []
        var rawValues: [Double] = []
        let unitScale: Double = (unit == .micrometers) ? 1000.0 : 1.0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let fields = trimmed.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" })
            guard fields.count >= 2, let xRaw = Double(fields[0]), let yRaw = Double(fields[1]) else {
                // Allow a single header row before numeric rows start.
                if wavelengths.isEmpty { continue }
                throw .invalidTable(file: file, reason: "unparseable row \"\(trimmed)\".")
            }
            guard xRaw.isFinite, yRaw.isFinite else {
                throw .invalidTable(file: file, reason: "non-finite value in row \"\(trimmed)\".")
            }
            if yRaw <= usgsDeletedChannelThreshold { continue }
            wavelengths.append(xRaw * unitScale)
            rawValues.append(yRaw)
        }

        guard wavelengths.count >= 2 else {
            throw .invalidTable(file: file, reason: "fewer than 2 valid spectral samples.")
        }

        // Ensure strictly increasing wavelengths.
        for i in 1..<wavelengths.count where wavelengths[i] <= wavelengths[i - 1] {
            throw .invalidTable(file: file, reason: "wavelengths are not strictly increasing near \(wavelengths[i]) nm.")
        }

        guard let first = wavelengths.first, let last = wavelengths.last,
            first <= grid.startNanometers, last >= grid.endNanometers
        else {
            throw .invalidTable(
                file: file,
                reason: "wavelength span [\(wavelengths.first ?? .nan), \(wavelengths.last ?? .nan)] nm does not cover "
                    + "[\(grid.startNanometers), \(grid.endNanometers)] nm."
            )
        }

        for value in rawValues {
            switch kind {
            case .reflectance:
                guard value >= 0, value <= 1 else {
                    throw .invalidTable(file: file, reason: "reflectance sample \(value) is outside [0, 1].")
                }
            case .illuminant:
                guard value >= 0 else {
                    throw .invalidTable(file: file, reason: "illuminant SPD sample \(value) is negative.")
                }
            }
        }

        switch kind {
        case .reflectance:
            let curve = DigitizedCurve(name: file, x: wavelengths, y: rawValues)
            return curve.resampled(onto: grid.wavelengths, edge: .hold)
        case .illuminant:
            return resampleEnergyPreserving(wavelengths: wavelengths, values: rawValues, onto: grid)
        }
    }

    /// Integrates a piecewise-linear illuminant SPD over each `[λ - Δλ/2, λ + Δλ/2]` bin and divides by `Δλ`,
    /// preserving narrow-band lamp spikes (e.g. 589 nm sodium D-line) that pointwise interpolation would miss.
    private static func resampleEnergyPreserving(
        wavelengths: [Double],
        values: [Double],
        onto grid: SpectralGrid
    ) -> [Double] {
        let halfStep = 0.5 * grid.stepNanometers
        return grid.wavelengths.map { center in
            let binStart = center - halfStep
            let binEnd = center + halfStep
            var area = 0.0
            for i in 0..<(wavelengths.count - 1) {
                let x0 = wavelengths[i]
                let x1 = wavelengths[i + 1]
                if x1 <= binStart { continue }
                if x0 >= binEnd { break }
                let u = max(binStart, x0)
                let v = min(binEnd, x1)
                let span = x1 - x0
                let y0 = values[i]
                let y1 = values[i + 1]
                let yu = y0 + (y1 - y0) * ((u - x0) / span)
                let yv = y0 + (y1 - y0) * ((v - x0) / span)
                area += 0.5 * (yu + yv) * (v - u)
            }
            return area / grid.stepNanometers
        }
    }
}
