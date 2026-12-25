import Foundation

/// Whole-frame measurement report comparing reference film scans against renders.
///
/// Emits numbers only, never image pixels or crops of third-party photos.
struct ScanGapReport: Codable, Sendable, Equatable {
    static let supportedFormatVersion = 1

    struct Settings: Codable, Sendable, Equatable {
        let frameWidthMillimetres: Double
        /// Grain and tone are measured with every image filtered down to this long edge, one pixel pitch on the film.
        /// Rims are measured in mm at each image's own pitch.
        let longEdgePixels: Int
        let tileSize: Int
        let clipThreshold: Double
        let haloThreshold: Double

        /// `longEdges` are those of every image compared; the smallest sets the pitch.
        init(
            frameWidthMillimetres: Double = MeasuredFrame.defaultFrameWidthMillimetres,
            longEdges: [Int]
        ) {
            self.frameWidthMillimetres = frameWidthMillimetres
            self.longEdgePixels = max(1, Int(Double(longEdges.min() ?? 1) / MeasuredFrame.minimumReduction))
            tileSize = GrainMetrics.tileSize
            clipThreshold = HalationMetrics.clipThreshold
            haloThreshold = HalationMetrics.haloThreshold
        }
    }

    struct ImageReport: Codable, Sendable, Equatable {
        let name: String
        let width: Int
        let height: Int
        let grain: GrainMetrics
        let halation: HalationMetrics
        let toneColor: ToneColorMetrics

        static func measure(_ frame: MeasuredFrame, settings: Settings) -> ImageReport {
            let resampled = frame.resampled(toLongEdge: settings.longEdgePixels)
            return ImageReport(
                name: frame.name,
                width: frame.width,
                height: frame.height,
                grain: GrainMetrics.measure(resampled),
                halation: HalationMetrics.measure(frame),
                toneColor: ToneColorMetrics.measure(resampled)
            )
        }
    }

    struct GapRow: Codable, Sendable, Equatable {
        let metric: String
        let unit: String
        let reference: Double?
        let render: Double?
        /// `render − reference` when both are available; the short way around for hues.
        let delta: Double?
    }

    let formatVersion: Int
    let settings: Settings
    let reference: Aggregate
    let render: Aggregate
    let gaps: [GapRow]
    let referenceImages: [ImageReport]
    let renderImages: [ImageReport]

    /// Compares frames at the coarsest pitch among them.
    static func compare(reference: [MeasuredFrame], render: [MeasuredFrame]) -> ScanGapReport {
        let frames = reference + render
        precondition(!frames.isEmpty, "compare requires at least one frame")
        let settings = Settings(
            frameWidthMillimetres: frames[0].frameWidthMillimetres,
            longEdges: frames.map { max($0.width, $0.height) })
        return compare(
            referenceReports: reference.map { ImageReport.measure($0, settings: settings) },
            renderReports: render.map { ImageReport.measure($0, settings: settings) },
            settings: settings
        )
    }

    /// Compares images already measured with `settings`.
    static func compare(
        referenceReports: [ImageReport],
        renderReports: [ImageReport],
        settings: Settings
    ) -> ScanGapReport {
        let reference = Aggregate(referenceReports)
        let render = Aggregate(renderReports)
        return ScanGapReport(
            formatVersion: supportedFormatVersion,
            settings: settings,
            reference: reference,
            render: render,
            gaps: gapRows(reference: reference, render: render),
            referenceImages: referenceReports,
            renderImages: renderReports
        )
    }

    private static func gapRows(reference: Aggregate, render: Aggregate) -> [GapRow] {
        func row(
            _ metric: String, _ unit: String, difference: (Double, Double) -> Double = { $1 - $0 }, _ value: (Aggregate) -> Double?
        ) -> GapRow {
            let (a, b) = (value(reference), value(render))
            let delta: Double? = if let a, let b { difference(a, b) } else { nil }
            return GapRow(metric: metric, unit: unit, reference: a, render: b, delta: delta)
        }
        func hueRow(_ metric: String, _ value: (Aggregate) -> Double?) -> GapRow {
            row(metric, "°", difference: HueStatistics.difference(from:to:), value)
        }

        var rows = [
            row("Grain luma RMS", "codes", \.medianLumaRMSCodes),
            row("Grain density RMS", "D", \.medianDensityRMS),
        ]
        rows += BrightnessZone.allCases.enumerated().map { i, zone in
            row("Grain density RMS, \(zone.rawValue)", "D") { $0.medianZoneDensityRMS[i] }
        }
        rows += [
            row("Grain amplitude skew", "—", \.medianAmplitudeSkew),
            row("Grain color share", "ratio", \.medianColorShare),
            row("Grain NPS high/low", "ratio", \.medianHighToLowPower),
            row("Haloed share of sources", "0–1", \.haloedShare),
            row("Halation peak red excess", "codes", \.medianHalationPeakCodes),
            row("Halation peak distance", "mm", \.medianHalationPeakAtMm),
            row("Halation half-width", "mm", \.halationHalfWidthMm),
            row("Halation extent (gone)", "mm", \.halationGoneMm),
            hueRow("Halation rim hue", \.meanRimHueDegrees),
            row("Median red (p50)", "codes", \.meanRedP50),
            row("Median green (p50)", "codes", \.meanGreenP50),
            row("Median blue (p50)", "codes", \.meanBlueP50),
            hueRow("Shadow hue", \.meanShadowHueDegrees),
            hueRow("Highlight hue", \.meanHighlightHueDegrees),
            row("Mean saturation", "0–1", \.meanSaturation),
        ]
        let bandWidth = ToneColorMetrics.bandWidth
        rows += (0..<ToneColorMetrics.brightnessBands).map { band in
            let (from, to) = (Int((Double(band) * bandWidth).rounded()), Int((Double(band + 1) * bandWidth).rounded()))
            return row("Saturation, luma \(from)–\(to)", "0–1") { $0.meanSaturationByBrightness[band] }
        }
        return rows
    }

    func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    func markdownSummary() -> String {
        let posix = Locale(identifier: "en_US_POSIX")
        func format(_ value: Double?, signed: Bool = false) -> String {
            guard let value else { return "—" }
            return String(format: signed ? "%+.4f" : "%.4f", locale: posix, value)
        }
        func sourceLine(_ name: String, _ side: Aggregate) -> String {
            "\(name): \(side.totalHaloedSources) haloed of \(side.totalMeasuredSources) sources measured, "
                + "\(side.totalDetectedSources) found"
        }
        let pitch = 1000 * settings.frameWidthMillimetres / Double(settings.longEdgePixels)
        var lines = [
            "# Scan vs render gap report (`emulsion-measure`)",
            "",
            String(
                format:
                    "Settings: frame width %.1f mm, grain and color measured at %d px long edge (%.1f µm per pixel), tile %d px, clip ≥ %.0f, "
                    + "halo ≥ %.0f codes; %d reference images, %d renders.",
                locale: posix, settings.frameWidthMillimetres, settings.longEdgePixels, pitch, settings.tileSize,
                settings.clipThreshold, settings.haloThreshold, reference.imageCount, render.imageCount),
            "",
            "| Metric | Unit | Reference | Render | Render − reference |",
            "| --- | --- | ---: | ---: | ---: |",
        ]
        for gap in gaps {
            lines.append(
                "| \(gap.metric) | \(gap.unit) | \(format(gap.reference)) | \(format(gap.render)) "
                    + "| \(format(gap.delta, signed: true)) |")
        }
        lines += [
            "",
            sourceLine("reference", reference) + "; " + sourceLine("render", render) + ".",
            "",
        ]
        return lines.joined(separator: "\n")
    }
}
