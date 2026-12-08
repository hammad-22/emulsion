import EmulsionCore
import simd

/// Working RGB spaces the upsamplers are compared in; primaries come from `InputColorSpace`.
enum SpectralGamut: String, CaseIterable, Codable, Sendable {
    case sRGB
    case displayP3
    case rec2020

    private var colorSpace: InputColorSpace {
        switch self {
        case .sRGB: .rec709
        case .displayP3: .displayP3
        case .rec2020: .hlgRec2020
        }
    }

    /// RGB → XYZ with RGB white mapped to `white`, the spectral context's white rather than D65.
    func rgbToXYZ(white: SIMD3<Double>) -> simd_double3x3 {
        let p = colorSpace.primaries
        let whiteChromaticity = SIMD2(white.x, white.y) / (white.x + white.y + white.z)
        return ColorMath.rgbToXYZ(p.r, p.g, p.b, white: whiteChromaticity)
    }
}
