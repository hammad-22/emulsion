import CoreGraphics
import Foundation
import Testing

@testable import EmulsionKit

@Suite struct FalseColorTests {
    private static func linear(_ code: Int) -> Double {
        let value = Double(code) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func zone(luminance: Double) throws -> FalseColorZone {
        let stops = log2(luminance / 0.18)
        return try #require(FalseColorZone.all.last { $0.lowerStops.map { stops >= $0 } ?? true })
    }

    private static func expect(_ code: ScopeChart.Code, is zone: FalseColorZone, _ comment: String) {
        let distance = [(code.red, zone.red), (code.green, zone.green), (code.blue, zone.blue)].map { abs(Double($0) - $1 * 255) }
        #expect(distance.allSatisfy { $0 <= 1 }, "\(comment): \(code) is not \(zone.label)")
    }

    @Test func everyGrayCodeGetsTheColorOfItsStop() async throws {
        let ramp = try ScopeChart.image(width: 256, height: 2) { x, _ in (UInt8(x), UInt8(x), UInt8(x)) }
        let painted = try await ScopeMeter().falseColor(ramp)
        #expect(painted.width == 256 && painted.height == 2)
        for code in 0...255 {
            try Self.expect(
                ScopeChart.pixel(painted, x: code, y: 1), is: Self.zone(luminance: max(Self.linear(code), 1e-9)), "code \(code)")
        }
    }

    /// 18% gray is sRGB code 118; doubling or halving its light is one stop (codes 162 and 85).
    @Test(arguments: [(118, "0"), (162, "+1"), (85, "−1"), (218, "+2"), (255, "White")])
    func knownGraysReadTheirStops(code: Int, label: String) async throws {
        let gray = try ScopeChart.image(width: 1, height: 1) { _, _ in (UInt8(code), UInt8(code), UInt8(code)) }
        let zone = try #require(FalseColorZone.all.first { $0.label == label })
        try Self.expect(ScopeChart.pixel(await ScopeMeter().falseColor(gray), x: 0, y: 0), is: zone, "code \(code)")
    }

    @Test func colorsAreReadByLuminanceNotByTheirBrightestChannel() async throws {
        let bars = try ScopeChart.image(width: 8, height: 1) { x, _ in ScopeChart.bars[x] }
        let painted = try await ScopeMeter().falseColor(bars)
        for (x, bar) in ScopeChart.bars.enumerated() {
            let luminance = ScopeChart.luma(
                red: Self.linear(Int(bar.red)), green: Self.linear(Int(bar.green)), blue: Self.linear(Int(bar.blue)))
            try Self.expect(ScopeChart.pixel(painted, x: x, y: 0), is: Self.zone(luminance: max(luminance, 1e-9)), "bar \(x)")
        }
    }

    @Test func thePhotoStaysUpright() async throws {
        let chart = try ScopeChart.image(width: 2, height: 2) { x, y in y == 0 ? (255, 255, 255) : x == 0 ? (118, 118, 118) : (0, 0, 0) }
        let painted = try await ScopeMeter().falseColor(chart)
        let zones = FalseColorZone.all
        try Self.expect(ScopeChart.pixel(painted, x: 0, y: 0), is: zones[9], "top")
        try Self.expect(ScopeChart.pixel(painted, x: 0, y: 1), is: zones[6], "bottom left")
        try Self.expect(ScopeChart.pixel(painted, x: 1, y: 1), is: zones[0], "bottom right")
    }

    @Test func zonesRunFromDarkToWhiteWithoutGaps() {
        let starts = FalseColorZone.all.dropFirst().compactMap(\.lowerStops)
        #expect(starts.count == FalseColorZone.all.count - 1)
        #expect(starts == starts.sorted())
        #expect(starts.last.map { $0 < log2(1 / 0.18) } == true)
    }
}
