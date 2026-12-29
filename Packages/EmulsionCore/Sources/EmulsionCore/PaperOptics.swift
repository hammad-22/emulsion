import Foundation

/// Williams–Clapper reflectance of dyed gelatin on a white base, lit at 45° and read at 0° (docs/CONSTANTS.md,
/// "PaperReflection"). Kernel `paperReflectance` mirrors it; `EmulsionFit`'s `PaperReflection` derives the constants.
enum PaperOptics {
    /// Layer thicknesses crossed in and out at n = 1.53, m.
    static let pathExponent = 2.12765521
    /// Share of light entering at 45° and leaving at 0° at n = 1.53, C.
    static let directTransmission = 0.386197717
    /// r(t) at n = 1.53, at even steps of u = 1 − √(1 − t).
    static let internalReflectanceTable: [Double] = [
        0, 2.17638395e-05, 0.000128352386, 0.000371081975, 0.000795592349, 0.0014441635, 0.00235641149, 0.00356958754,
        0.00511872091, 0.00703668661, 0.00935423245, 0.0120999822, 0.015300424, 0.0189798889, 0.0231605229, 0.0278622554,
        0.033102763, 0.0388974327, 0.0452593224, 0.052199121, 0.0597251073, 0.067843109, 0.0765564607, 0.0858659626,
        0.0957698391, 0.106263697, 0.117340486, 0.128990456, 0.141201122, 0.153957221, 0.167240679, 0.181030571,
        0.195303093, 0.210031524, 0.225186201, 0.24073449, 0.256640763, 0.272866382, 0.289369679, 0.306105951,
        0.323027454, 0.340083411, 0.35722002, 0.374380479, 0.39150502, 0.408530955, 0.425392742, 0.442022064,
        0.458347932, 0.474296816, 0.489792804, 0.504757793, 0.519111732, 0.532772907, 0.545658295, 0.557683988,
        0.568765715, 0.578819478, 0.587762334, 0.595513374, 0.601994946, 0.607134246, 0.610865416, 0.613132488,
        0.613893965,
    ]

    private static func internalReflectance(singlePassDensity density: Double) -> Double {
        let steps = internalReflectanceTable.count - 1
        let position = (1 - (-expm1(-M_LN10 * density)).squareRoot()) * Double(steps)
        let i = min(Int(position), steps - 1)
        return internalReflectanceTable[i] + (position - Double(i)) * (internalReflectanceTable[i + 1] - internalReflectanceTable[i])
    }

    /// `singlePassDensity` is the dyes' alone; below 0 (a matrix's negative entries near white) it counts as no dye.
    static func reflectance(singlePassDensity: Double, baseReflectance: Double, surfaceReflectance: Double) -> Double {
        let density = max(singlePassDensity, 0)
        return surfaceReflectance + directTransmission * baseReflectance * pow(10, -pathExponent * density)
            / (1 - baseReflectance * internalReflectance(singlePassDensity: density))
    }
}
