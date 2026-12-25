import Foundation
import simd

/// Björn Ottosson's OKLab from linear sRGB, mirrored by `toLab` and `fromLab` in Emulsion.ci.metal.
enum OKLab {
    private static let coneFromSRGB = simd_double3x3(rows: [
        SIMD3(0.4122214708, 0.5363325363, 0.0514459929), SIMD3(0.2119034982, 0.6806995451, 0.1073969566),
        SIMD3(0.0883024619, 0.2817188376, 0.6299787005),
    ])
    private static let labFromCone = simd_double3x3(rows: [
        SIMD3(0.2104542553, 0.7936177850, -0.0040720468), SIMD3(1.9779984951, -2.4285922050, 0.4505937099),
        SIMD3(0.0259040371, 0.7827717662, -0.8086757660),
    ])
    private static let coneFromLab = simd_double3x3(rows: [
        SIMD3(1, 0.3963377774, 0.2158037573), SIMD3(1, -0.1055613458, -0.0638541728), SIMD3(1, -0.0894841775, -1.2914855480),
    ])
    private static let sRGBFromCone = simd_double3x3(rows: [
        SIMD3(4.0767416621, -3.3077115913, 0.2309699292), SIMD3(-1.2684380046, 2.6097574011, -0.3413193965),
        SIMD3(-0.0041960863, -0.7034186147, 1.7076147010),
    ])

    static func lab(fromSRGB rgb: SIMD3<Double>) -> SIMD3<Double> {
        let cone = coneFromSRGB * rgb
        return labFromCone * SIMD3(cbrt(cone.x), cbrt(cone.y), cbrt(cone.z))
    }

    static func sRGB(fromLab lab: SIMD3<Double>) -> SIMD3<Double> {
        let root = coneFromLab * lab
        return sRGBFromCone * (root * root * root)
    }
}
