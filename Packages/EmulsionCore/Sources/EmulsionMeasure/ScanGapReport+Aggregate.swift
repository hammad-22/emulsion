import Foundation

extension ScanGapReport {
    /// One folder's numbers. Grain and tone give each image one vote; rims give each haloed source one, and
    /// half-width and extent are read from the median of all their profiles, as on the film (FILM-THEORY.md §6.1).
    /// A value no image could give is nil.
    struct Aggregate: Codable, Sendable, Equatable {
        let imageCount: Int
        let medianLumaRMSCodes: Double?
        let medianDensityRMS: Double?
        /// By `GrainMetrics.zones`: shadows, midtones, highlights.
        let medianZoneDensityRMS: [Double?]
        let medianAmplitudeSkew: Double?
        let medianColorShare: Double?
        let medianHighToLowPower: Double?
        let totalDetectedSources: Int
        let totalMeasuredSources: Int
        let totalHaloedSources: Int
        let medianHalationPeakCodes: Double?
        let medianHalationPeakAtMm: Double?
        /// Where the median profile falls under half of its peak.
        let halationHalfWidthMm: Double?
        /// Where it falls under 2% of its peak.
        let halationGoneMm: Double?
        let meanRimHueDegrees: Double?
        let meanShadowHueDegrees: Double?
        let meanHighlightHueDegrees: Double?
        let meanSaturation: Double?
        let meanSaturationByBrightness: [Double?]
        let meanRedP50: Double?
        let meanGreenP50: Double?
        let meanBlueP50: Double?

        var haloedShare: Double? {
            totalMeasuredSources > 0 ? Double(totalHaloedSources) / Double(totalMeasuredSources) : nil
        }

        init(_ reports: [ImageReport]) {
            func median(_ value: (ImageReport) -> Double?) -> Double? { reports.compactMap(value).median }
            func mean(_ value: (ImageReport) -> Double?) -> Double? { reports.compactMap(value).mean }
            let rims = reports.flatMap(\.halation.rims)
            let profile = HalationMetrics.medianProfile(rims)

            imageCount = reports.count
            medianLumaRMSCodes = median(\.grain.overallLumaRMSCodes)
            medianDensityRMS = median(\.grain.overallDensityRMS)
            medianZoneDensityRMS = BrightnessZone.allCases.indices.map { zone in median { $0.grain.zones[zone].densityRMS } }
            medianAmplitudeSkew = median(\.grain.amplitudeSkew)
            medianColorShare = median(\.grain.colorShare)
            medianHighToLowPower = median(\.grain.highToLowPower)
            totalDetectedSources = reports.reduce(0) { $0 + $1.halation.detectedSourceCount }
            totalMeasuredSources = reports.reduce(0) { $0 + $1.halation.measuredSourceCount }
            totalHaloedSources = rims.count
            medianHalationPeakCodes = rims.map(\.peakRedExcess).median
            medianHalationPeakAtMm = rims.map(\.peakAtMillimetres).median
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
    }
}
