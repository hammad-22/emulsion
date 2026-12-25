import Foundation
import simd

/// Perceptual color spaces and differences shared by the offline tools and the tests (no render uses them).
extension ColorMath {
    // MARK: CIELAB and CIEDE2000

    /// CIE 1976 L*a*b* of `xyz` relative to `white` (both with the same Y scale); sourced: CIE 15:2004, δ = 6/29.
    package static func cieLab(fromXYZ xyz: SIMD3<Double>, white: SIMD3<Double>) -> SIMD3<Double> {
        let f = SIMD3(labCompand(xyz.x / white.x), labCompand(xyz.y / white.y), labCompand(xyz.z / white.z))
        return SIMD3(116 * f.y - 16, 500 * (f.x - f.y), 200 * (f.y - f.z))
    }

    private static func labCompand(_ t: Double) -> Double {
        let delta = 6.0 / 29
        return t > delta * delta * delta ? cbrt(t) : t / (3 * delta * delta) + 4.0 / 29
    }

    /// CIEDE2000 between two L*a*b* colors (Sharma, Wu & Dalal 2005, "The CIEDE2000 color-difference formula:
    /// implementation notes…", Color Res. Appl. 30(1)); checked against their 34 test pairs.
    package static func deltaE2000(_ lab1: SIMD3<Double>, _ lab2: SIMD3<Double>) -> Double {
        let g = 0.5 * (1 - chromaWeight((hypot(lab1.y, lab1.z) + hypot(lab2.y, lab2.z)) / 2))
        let a1 = (1 + g) * lab1.y
        let a2 = (1 + g) * lab2.y
        let c1 = hypot(a1, lab1.z)
        let c2 = hypot(a2, lab2.z)
        let h1 = hueDegrees(a1, lab1.z)
        let h2 = hueDegrees(a2, lab2.z)

        let deltaL = lab2.x - lab1.x
        let deltaC = c2 - c1
        let chromaProduct = c1 * c2
        var deltaHue = 0.0
        if chromaProduct != 0 {
            deltaHue = h2 - h1
            if deltaHue > 180 { deltaHue -= 360 } else if deltaHue < -180 { deltaHue += 360 }
        }
        let deltaH = 2 * chromaProduct.squareRoot() * sin(radians(deltaHue / 2))

        let lMean = (lab1.x + lab2.x) / 2
        let cMean = (c1 + c2) / 2
        var hMean = h1 + h2
        if chromaProduct != 0 {
            hMean = abs(h1 - h2) <= 180 ? hMean / 2 : (hMean < 360 ? (hMean + 360) / 2 : (hMean - 360) / 2)
        }
        let t =
            1 - 0.17 * cos(radians(hMean - 30)) + 0.24 * cos(radians(2 * hMean)) + 0.32 * cos(radians(3 * hMean + 6))
            - 0.20 * cos(radians(4 * hMean - 63))
        let lOffset = (lMean - 50) * (lMean - 50)
        let sL = 1 + 0.015 * lOffset / (20 + lOffset).squareRoot()
        let sC = 1 + 0.045 * cMean
        let sH = 1 + 0.015 * cMean * t
        let deltaTheta = 30 * exp(-pow((hMean - 275) / 25, 2))
        let rT = -sin(radians(2 * deltaTheta)) * 2 * chromaWeight(cMean)

        let l = deltaL / sL
        let c = deltaC / sC
        let h = deltaH / sH
        return (l * l + c * c + h * h + rT * c * h).squareRoot()
    }

    /// √(C⁷ / (C⁷ + 25⁷)), the chroma weight in CIEDE2000's G and R_C.
    private static func chromaWeight(_ chroma: Double) -> Double {
        let c7 = pow(chroma, 7)
        return (c7 / (c7 + pow(25, 7))).squareRoot()
    }

    private static func hueDegrees(_ a: Double, _ b: Double) -> Double {
        guard a != 0 || b != 0 else { return 0 }
        let h = atan2(b, a) * 180 / .pi
        return h < 0 ? h + 360 : h
    }

    private static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

    // MARK: OKLab

    /// Ottosson (2020) OKLab from linear sRGB: the Swift mirror of `toLab` in `Emulsion.ci.metal` (M1: linear sRGB →
    /// LMS, M2: cube-root LMS → OKLab). No clamping: out-of-gamut light keeps its hue.
    package static func oklab(fromLinearSRGB rgb: SIMD3<Double>) -> SIMD3<Double> {
        let lms = oklabLMSFromLinearSRGB * rgb
        return oklabFromLMSCubeRoot * SIMD3(cbrt(lms.x), cbrt(lms.y), cbrt(lms.z))
    }

    /// Linear sRGB from OKLab, the inverse of `oklab(fromLinearSRGB:)` (the kernel's `fromLab`).
    package static func linearSRGB(fromOKLab lab: SIMD3<Double>) -> SIMD3<Double> {
        let lmsCubeRoot = lmsCubeRootFromOKLab * lab
        return linearSRGBFromOKLabLMS * (lmsCubeRoot * lmsCubeRoot * lmsCubeRoot)
    }

    private static let oklabLMSFromLinearSRGB = simd_double3x3(rows: [
        SIMD3(0.4122214708, 0.5363325363, 0.0514459929),
        SIMD3(0.2119034982, 0.6806995451, 0.1073969566),
        SIMD3(0.0883024619, 0.2817188376, 0.6299787005),
    ])
    private static let oklabFromLMSCubeRoot = simd_double3x3(rows: [
        SIMD3(0.2104542553, 0.7936177850, -0.0040720468),
        SIMD3(1.9779984951, -2.4285922050, 0.4505937099),
        SIMD3(0.0259040371, 0.7827717662, -0.8086757660),
    ])
    private static let lmsCubeRootFromOKLab = oklabFromLMSCubeRoot.inverse
    private static let linearSRGBFromOKLabLMS = oklabLMSFromLinearSRGB.inverse
}
