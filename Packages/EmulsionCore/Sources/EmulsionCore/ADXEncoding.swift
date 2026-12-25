/// Printing density above the film base as integer codes (SMPTE ST 2065-3:2020; docs/CONSTANTS.md, "ADXEncoding").
/// The film base sits above code 0, so densities below it are valid and stay negative.
package enum ADXEncoding: CaseIterable, Sendable {
    case adx10
    case adx16

    /// The standard's k for red, green and blue.
    package static let channelGains = SIMD3(1.00, 0.92, 0.95)
    /// ADX16 codes per ADX10 code.
    private static let codeRatio: UInt32 = 16

    var baseCode: Double { self == .adx10 ? 95 : 1520 }
    var maximumCode: Double { self == .adx10 ? 1023 : 65535 }
    private var codesPerDensity: SIMD3<Double> { (self == .adx10 ? 500 : 8000) * Self.channelGains }

    func density(code: SIMD3<UInt16>) -> SIMD3<Double> {
        (SIMD3<Double>(code) - baseCode) / codesPerDensity
    }

    /// The nearest code, halves rounding up, clipped to the encoding's range. A density that isn't a number gives code 0.
    func code(density: SIMD3<Double>) -> SIMD3<UInt16> {
        let codes = density * codesPerDensity + baseCode
        return Self.mapChannels(codes) { $0 > 0 ? UInt16(min($0 + 0.5, maximumCode)) : 0 }
    }

    static func adx16(fromADX10 code: SIMD3<UInt16>) -> SIMD3<UInt16> {
        mapChannels(code) { UInt16(min(UInt32($0), UInt32(ADXEncoding.adx10.maximumCode)) * codeRatio) }
    }

    /// Halves round to the even ADX10 code (ST 2065-3 Eq. 4).
    static func adx10(fromADX16 code: SIMD3<UInt16>) -> SIMD3<UInt16> {
        mapChannels(code) {
            let isOdd = UInt32($0) / codeRatio % 2 == 1
            let rounded = (UInt32($0) + (isOdd ? 8 : 7)) / codeRatio
            return UInt16(min(rounded, UInt32(ADXEncoding.adx10.maximumCode)))
        }
    }

    private static func mapChannels<Scalar: SIMDScalar>(_ value: SIMD3<Scalar>, _ transform: (Scalar) -> UInt16) -> SIMD3<UInt16> {
        SIMD3(transform(value.x), transform(value.y), transform(value.z))
    }
}
