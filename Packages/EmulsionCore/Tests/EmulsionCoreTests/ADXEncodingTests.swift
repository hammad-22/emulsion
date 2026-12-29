import Testing

@testable import EmulsionCore

/// Expected values are worked by hand from SMPTE ST 2065-3:2020 Eqs. 1–4.
struct ADXEncodingTests {
    static let base: [(ADXEncoding, UInt16)] = [(.adx10, 95), (.adx16, 1520)]

    static func isClose(_ value: SIMD3<Double>, _ expected: SIMD3<Double>) -> Bool {
        (0..<3).allSatisfy { abs(value[$0] - expected[$0]) < 1e-12 }
    }

    @Test(arguments: base)
    func filmBaseIsZeroDensity(_ encoding: ADXEncoding, _ code: UInt16) {
        #expect(encoding.density(code: SIMD3(repeating: code)) == .zero)
        #expect(encoding.code(density: .zero) == SIMD3(repeating: code))
    }

    @Test(arguments: [(ADXEncoding.adx10, SIMD3<UInt16>(595, 555, 570)), (.adx16, SIMD3<UInt16>(9520, 8880, 9120))])
    func unitDensityFollowsEachChannelsGain(_ encoding: ADXEncoding, _ code: SIMD3<UInt16>) {
        #expect(encoding.code(density: SIMD3(repeating: 1)) == code)
        #expect(Self.isClose(encoding.density(code: code), SIMD3(repeating: 1)))
    }

    @Test func channelsStayApart() {
        let density = SIMD3(0.5, 1.0, -0.1)
        let code = SIMD3<UInt16>(5520, 8880, 760)
        #expect(ADXEncoding.adx16.code(density: density) == code)
        #expect(Self.isClose(ADXEncoding.adx16.density(code: code), density))
    }

    @Test(arguments: ADXEncoding.allCases)
    func everyCodeRoundTrips(_ encoding: ADXEncoding) {
        let changed = (0...UInt16(encoding.maximumCode)).filter {
            let code = SIMD3(repeating: $0)
            return encoding.code(density: encoding.density(code: code)) != code
        }
        #expect(changed.isEmpty)
    }

    @Test(arguments: ADXEncoding.allCases)
    func densityBelowTheBaseStaysNegative(_ encoding: ADXEncoding) {
        #expect(Self.isClose(encoding.density(code: .zero), SIMD3(-0.19, -0.19 / 0.92, -0.19 / 0.95)))
    }

    @Test func tenBitCeilingDiffersByChannel() {
        let ceiling = ADXEncoding.adx10.density(code: SIMD3(repeating: 1023))
        #expect(Self.isClose(ceiling, SIMD3(1.856, 1.856 / 0.92, 1.856 / 0.95)))
    }

    @Test(arguments: ADXEncoding.allCases)
    func densitiesOutsideTheRangeClip(_ encoding: ADXEncoding) {
        let top = UInt16(encoding.maximumCode)
        #expect(encoding.code(density: SIMD3(100, .infinity, -100)) == SIMD3(top, top, 0))
        #expect(encoding.code(density: SIMD3(.nan, -.infinity, 0)) == SIMD3(0, 0, UInt16(encoding.baseCode)))
    }

    /// ±1/128 density is ±62.5 red codes: exactly 1582.5 and 1457.5.
    @Test func halfCodesRoundUp() {
        #expect(ADXEncoding.adx16.code(density: SIMD3(1.0 / 128, 0, 0)).x == 1583)
        #expect(ADXEncoding.adx16.code(density: SIMD3(-1.0 / 128, 0, 0)).x == 1458)
    }

    /// 1512 is 94.5 and 1528 is 95.5: halves go to the even code.
    @Test(arguments: [(1512, 94), (1513, 95), (1520, 95), (1527, 95), (1528, 96), (1529, 96), (0, 0), (65535, 1023)] as [(UInt16, UInt16)])
    func sixteenBitReducesToTheNearestTenBitCode(_ sixteen: UInt16, _ ten: UInt16) {
        #expect(ADXEncoding.adx10(fromADX16: SIMD3(sixteen, 1520, 0)) == SIMD3(ten, 95, 0))
    }

    @Test func tenBitSurvivesSixteenBit() {
        for value in UInt16(0)...1023 {
            let code = SIMD3(value, 1023 - value, 95)
            let widened = ADXEncoding.adx16(fromADX10: code)
            #expect(widened == SIMD3(value * 16, (1023 - value) * 16, 1520))
            #expect(ADXEncoding.adx10(fromADX16: widened) == code)
        }
    }
}
