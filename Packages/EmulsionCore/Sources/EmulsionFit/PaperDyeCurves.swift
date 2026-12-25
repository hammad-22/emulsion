/// What a paper sheet's dye chart plots; sheets don't say (docs/CONSTANTS.md, "PaperDyeCurves").
enum PaperDyeCurves: String, CaseIterable, Codable, Sendable {
    case reflectionAboveBase, reflectionIncludingBase, singlePass

    /// Used when the chart has no neutral to decide by; assumed.
    static let fallback = Self.reflectionAboveBase

    /// Readings below the base's own density count as no dye.
    func singlePassDensity(drawn: Double, baseReflectance: Double, reflection: PaperReflection) throws(PaperPrintError) -> Double {
        let baseDensity = reflection.density(singlePassDensity: 0, baseReflectance: baseReflectance)
        let density: Double
        switch self {
        case .reflectionAboveBase: density = baseDensity + max(drawn, 0)
        case .reflectionIncludingBase: density = max(drawn, baseDensity)
        case .singlePass: return max(drawn, 0)
        }
        return try reflection.singlePassDensity(forDensity: density, baseReflectance: baseReflectance)
    }

    func drawn(singlePassDensity: Double, baseReflectance: Double, reflection: PaperReflection) -> Double {
        let density = reflection.density(singlePassDensity: singlePassDensity, baseReflectance: baseReflectance)
        switch self {
        case .reflectionAboveBase: return density - reflection.density(singlePassDensity: 0, baseReflectance: baseReflectance)
        case .reflectionIncludingBase: return density
        case .singlePass: return singlePassDensity
        }
    }
}
