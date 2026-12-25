import Foundation

extension ScanGapReport {
    /// One folder's numbers. Grain and tone give each image one vote; rims give each haloed source one, and
    /// half-width and extent are read from the median of all their profiles, as on the film (FILM-THEORY.md §6.1).
    /// A value no image could give is nil.
    public struct Aggregate: Codable, Sendable, Equatable {
        public let imageCount: Int
        public let medianLumaRMSCodes: Double?
        public let medianDensityRMS: Double?
        /// By `GrainMetrics.zones`: shadows, midtones, highlights.
        public let medianZoneDensityRMS: [Double?]
        public let medianAmplitudeSkew: Double?
        public let medianColorShare: Double?
        public let medianHighToLowPower: Double?
        public let totalDetectedSources: Int
        public let totalMeasuredSources: Int
        public let totalHaloedSources: Int
        public let medianHalationPeakCodes: Double?
        public let medianHalationPeakAtMm: Double?
        /// Where the median profile falls under half of its peak.
        public let halationHalfWidthMm: Double?
        /// Where it falls under 2% of its peak.
        public let halationGoneMm: Double?
        public let meanRimHueDegrees: Double?
        public let meanShadowHueDegrees: Double?
        public let meanHighlightHueDegrees: Double?
        public let meanSaturation: Double?
        public let meanSaturationByBrightness: [Double?]
        public let meanRedP50: Double?
        public let meanGreenP50: Double?
        public let meanBlueP50: Double?

        var haloedShare: Double? {
            totalMeasuredSources > 0 ? Double(totalHaloedSources) / Double(totalMeasuredSources) : nil
        }

        init(_ reports: [ImageReport]) {
            func median(_ value: (ImageReport) -> Double?) -> Double? { Self.median(reports.compactMap(value)) }
            func mean(_ value: (ImageReport) -> Double?) -> Double? { Self.mean(reports.compactMap(value)) }
            let rims = reports.flatMap(\.halation.rims)
            let profile = HalationMetrics.medianProfile(rims)

            imageCount = reports.count
            medianLumaRMSCodes = median(\.grain.overallLumaRMSCodes)
            medianDensityRMS = median(\.grain.overallDensityRMS)
            medianZoneDensityRMS = GrainMetrics.zoneNames.indices.map { zone in median { $0.grain.zones[zone].densityRMS } }
            medianAmplitudeSkew = median(\.grain.amplitudeSkew)
            medianColorShare = median(\.grain.colorShare)
            medianHighToLowPower = median(\.grain.highToLowPower)
            totalDetectedSources = reports.reduce(0) { $0 + $1.halation.detectedSourceCount }
            totalMeasuredSources = reports.reduce(0) { $0 + $1.halation.measuredSourceCount }
            totalHaloedSources = rims.count
            medianHalationPeakCodes = Self.median(rims.map(\.peakRedExcess))
            medianHalationPeakAtMm = Self.median(rims.map(\.peakAtMillimetres))
            halationHalfWidthMm = HalationMetrics.fall(profile, under: 0.5)
            halationGoneMm = HalationMetrics.fall(profile, under: 0.02)
            meanRimHueDegrees = HueStatistics.mean(rims.compactMap(\.hueDegrees))
            meanShadowHueDegrees = HueStatistics.mean(reports.compactMap(\.toneColor.shadowHueDegrees))
            meanHighlightHueDegrees = HueStatistics.mean(reports.compactMap(\.toneColor.highlightHueDegrees))
            meanSaturation = mean(\.toneColor.meanSaturation)
            meanSaturationByBrightness = (0..<ToneColorMetrics.brightnessBands).map { band in
                mean { $0.toneColor.saturationByBrightness[band] }
            }
            meanRedP50 = mean(\.toneColor.red.p50)
            meanGreenP50 = mean(\.toneColor.green.p50)
            meanBlueP50 = mean(\.toneColor.blue.p50)
        }

        private static func median(_ values: [Double]) -> Double? { values.isEmpty ? nil : GrainMetrics.median(values) }

        private static func mean(_ values: [Double]) -> Double? {
            values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
    }
}
