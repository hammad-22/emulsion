import Foundation

/// Whole-frame measurement report comparing reference film scans against renders (MOV-175).
///
/// Emits aggregate numbers only — never image pixels or crops of third-party photos.
public struct ScanGapReport: Codable, Sendable, Equatable {
    public static let supportedFormatVersion = 1
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    public struct Settings: Codable, Sendable, Equatable {
        public let frameWidthMillimetres: Double
        public let tileSize: Int
        public let clipThreshold: Double
        public let haloThreshold: Double

        public init(
            frameWidthMillimetres: Double = MeasuredFrame.defaultFrameWidthMillimetres,
            tileSize: Int = GrainMetrics.defaultTileSize,
            clipThreshold: Double = HalationMetrics.defaultClipThreshold,
            haloThreshold: Double = HalationMetrics.defaultHaloThreshold
        ) {
            self.frameWidthMillimetres = frameWidthMillimetres
            self.tileSize = tileSize
            self.clipThreshold = clipThreshold
            self.haloThreshold = haloThreshold
        }
    }

    public struct ImageReport: Codable, Sendable, Equatable {
        public let name: String
        public let width: Int
        public let height: Int
        public let frameWidthMillimetres: Double
        public let grain: GrainMetrics
        public let halation: HalationMetrics
        public let toneColor: ToneColorMetrics

        public static func measure(_ frame: MeasuredFrame, settings: Settings = Settings()) -> ImageReport {
            ImageReport(
                name: frame.name,
                width: frame.width,
                height: frame.height,
                frameWidthMillimetres: frame.frameWidthMillimetres,
                grain: GrainMetrics.measure(frame, tileSize: settings.tileSize),
                halation: HalationMetrics.measure(
                    frame, clipThreshold: settings.clipThreshold, haloThreshold: settings.haloThreshold),
                toneColor: ToneColorMetrics.measure(frame)
            )
        }
    }

    public struct Aggregate: Codable, Sendable, Equatable {
        public let imageCount: Int
        public let medianLumaRMSCodes: Double?
        public let medianDensityRMS: Double?
        public let medianAmplitudeSkew: Double?
        public let medianColorShare: Double?
        public let medianHighToLowPower: Double?
        public let totalDetectedSources: Int
        public let totalHaloedSources: Int
        public let medianHalationPeakCodes: Double?
        public let medianHalationHalfWidthMm: Double?
        public let medianHalationGoneMm: Double?
        public let meanSaturation: Double
        public let meanRedP50: Double
        public let meanGreenP50: Double
        public let meanBlueP50: Double

        public static func summarize(_ reports: [ImageReport]) -> Aggregate {
            let count = reports.count
            let invCount = 1.0 / Double(max(1, count))
            let grainReports = reports.filter { $0.grain.flatTileCount > 0 }
            let peaks = reports.compactMap(\.halation.medianPeakRedExcess)
            let halfs = reports.compactMap(\.halation.medianHalfWidthMillimetres)
            let gones = reports.compactMap(\.halation.medianGoneMillimetres)
            return Aggregate(
                imageCount: count,
                medianLumaRMSCodes: grainReports.isEmpty ? nil : GrainMetrics.median(grainReports.map(\.grain.overallLumaRMSCodes)),
                medianDensityRMS: grainReports.isEmpty ? nil : GrainMetrics.median(grainReports.map(\.grain.overallDensityRMS)),
                medianAmplitudeSkew: grainReports.isEmpty ? nil : GrainMetrics.median(grainReports.map(\.grain.amplitudeSkew)),
                medianColorShare: grainReports.isEmpty ? nil : GrainMetrics.median(grainReports.map(\.grain.colorShare)),
                medianHighToLowPower: grainReports.isEmpty ? nil : GrainMetrics.median(grainReports.map(\.grain.highToLowPower)),
                totalDetectedSources: reports.reduce(0) { $0 + $1.halation.detectedSourceCount },
                totalHaloedSources: reports.reduce(0) { $0 + $1.halation.haloedSourceCount },
                medianHalationPeakCodes: peaks.isEmpty ? nil : GrainMetrics.median(peaks),
                medianHalationHalfWidthMm: halfs.isEmpty ? nil : GrainMetrics.median(halfs),
                medianHalationGoneMm: gones.isEmpty ? nil : GrainMetrics.median(gones),
                meanSaturation: reports.reduce(0.0) { $0 + $1.toneColor.meanSaturation } * invCount,
                meanRedP50: reports.reduce(0.0) { $0 + $1.toneColor.red.p50 } * invCount,
                meanGreenP50: reports.reduce(0.0) { $0 + $1.toneColor.green.p50 } * invCount,
                meanBlueP50: reports.reduce(0.0) { $0 + $1.toneColor.blue.p50 } * invCount
            )
        }
    }

    public struct GapRow: Codable, Sendable, Equatable {
        public let metric: String
        public let unit: String
        public let reference: Double?
        public let render: Double?
        /// `render − reference` when both are available.
        public let delta: Double?
    }

    public let formatVersion: Int
    public let settings: Settings
    public let reference: Aggregate
    public let render: Aggregate
    public let gaps: [GapRow]
    public let referenceImages: [ImageReport]
    public let renderImages: [ImageReport]

    public static func compare(
        reference referenceFrames: [MeasuredFrame],
        render renderFrames: [MeasuredFrame],
        settings: Settings = Settings()
    ) -> ScanGapReport {
        compare(
            referenceReports: referenceFrames.map { ImageReport.measure($0, settings: settings) },
            renderReports: renderFrames.map { ImageReport.measure($0, settings: settings) },
            settings: settings
        )
    }

    public static func compare(
        referenceReports: [ImageReport],
        renderReports: [ImageReport],
        settings: Settings = Settings()
    ) -> ScanGapReport {
        let refAgg = Aggregate.summarize(referenceReports)
        let renAgg = Aggregate.summarize(renderReports)

        func row(_ metric: String, _ unit: String, _ a: Double?, _ b: Double?) -> GapRow {
            let delta: Double? = if let a, let b { b - a } else { nil }
            return GapRow(metric: metric, unit: unit, reference: a, render: b, delta: delta)
        }

        let gaps: [GapRow] = [
            row("Grain luma RMS", "codes", refAgg.medianLumaRMSCodes, renAgg.medianLumaRMSCodes),
            row("Grain density RMS", "D", refAgg.medianDensityRMS, renAgg.medianDensityRMS),
            row("Grain amplitude skew", "—", refAgg.medianAmplitudeSkew, renAgg.medianAmplitudeSkew),
            row("Grain color share", "ratio", refAgg.medianColorShare, renAgg.medianColorShare),
            row("Grain NPS high/low", "ratio", refAgg.medianHighToLowPower, renAgg.medianHighToLowPower),
            row("Halation peak red excess", "codes", refAgg.medianHalationPeakCodes, renAgg.medianHalationPeakCodes),
            row("Halation half-width", "mm", refAgg.medianHalationHalfWidthMm, renAgg.medianHalationHalfWidthMm),
            row("Halation extent (gone)", "mm", refAgg.medianHalationGoneMm, renAgg.medianHalationGoneMm),
            row("Mean saturation", "0–1", refAgg.meanSaturation, renAgg.meanSaturation),
            row("Median red (p50)", "codes", refAgg.meanRedP50, renAgg.meanRedP50),
            row("Median green (p50)", "codes", refAgg.meanGreenP50, renAgg.meanGreenP50),
            row("Median blue (p50)", "codes", refAgg.meanBlueP50, renAgg.meanBlueP50),
        ]

        return ScanGapReport(
            formatVersion: supportedFormatVersion,
            settings: settings,
            reference: refAgg,
            render: renAgg,
            gaps: gaps,
            referenceImages: referenceReports,
            renderImages: renderReports
        )
    }

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public func markdownSummary() -> String {
        func fmt(_ value: Double?, signed: Bool = false) -> String {
            guard let value else { return "—" }
            return String(format: signed ? "%+.4f" : "%.4f", locale: Self.posixLocale, value)
        }
        var lines = [
            "# Scan vs Render Gap Report (`emulsion-measure`, MOV-175)",
            "",
            String(
                format:
                    "Settings: frame width %.1f mm · tile %d px · clip ≥ %.0f · halo ≥ %.0f codes · "
                    + "reference %d images · render %d images",
                locale: Self.posixLocale,
                settings.frameWidthMillimetres, settings.tileSize, settings.clipThreshold, settings.haloThreshold,
                reference.imageCount, render.imageCount),
            "",
            "| Metric | Unit | Reference | Render | Delta (Render − Ref) |",
            "| --- | --- | ---: | ---: | ---: |",
        ]
        for gap in gaps {
            lines.append("| \(gap.metric) | \(gap.unit) | \(fmt(gap.reference)) | \(fmt(gap.render)) | \(fmt(gap.delta, signed: true)) |")
        }
        lines += [
            "",
            "Haloed sources: reference \(reference.totalHaloedSources)/\(reference.totalDetectedSources) · "
                + "render \(render.totalHaloedSources)/\(render.totalDetectedSources).",
            "",
        ]
        return lines.joined(separator: "\n")
    }
}
