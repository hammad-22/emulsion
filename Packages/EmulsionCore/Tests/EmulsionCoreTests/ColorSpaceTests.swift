import XCTest
import simd

@testable import EmulsionCore

final class ColorSpaceTests: XCTestCase {
    let midGrayCodes: [(InputColorSpace, Double)] = [
        (.appleLog, 0.488272), (.appleLog2, 0.488272),
        (.sLog3SGamut3Cine, 420.0 / 1023), (.arriLogC3, 0.391007), (.vLog, 0.423311),
        (.davinciIntermediate, 0.336043), (.acescct, 0.4135884), (.hlgRec2020, 0.38),
    ]

    func testPublishedMidGrayCodesDecodeTo18Percent() {
        for (space, code) in midGrayCodes {
            XCTAssertEqual(ColorMath.decode(code, curve: space.curve), 0.18, accuracy: 2e-4, space.title)
        }
        let (a, b, c) = (ColorMath.LogC4.a, ColorMath.LogC4.b, ColorMath.LogC4.c)
        let code4 = ((log2(a * 0.18 + 64) - 6) / 14) * b + c
        XCTAssertEqual(ColorMath.decode(code4, curve: 4), 0.18, accuracy: 1e-6)
    }

    /// Apple Log 2 White Paper (September 2025, version 1.1), pages 4 and 6.
    func testAppleLog2MatchesApplesPaper() {
        let space = InputColorSpace.appleLog2
        for (light, code) in [(0.0, 0.150477), (0.18, 0.488272), (0.9, 0.681686), (12, 1)] {
            XCTAssertEqual(space.formulaInput(ofLight: light), code, accuracy: 1e-6)
            XCTAssertEqual(ColorMath.decode(code, curve: space.curve), light, accuracy: 1e-4)
        }
        let primaries = space.primaries
        XCTAssertEqual(primaries.r, [0.725, 0.301])
        XCTAssertEqual(primaries.g, [0.221, 0.814])
        XCTAssertEqual(primaries.b, [0.068, -0.076])
        XCTAssertEqual(primaries.white, [0.3127, 0.3290])
    }

    func testGamutMatricesKeepNeutralsNeutralIncludingACESWhite() {
        for space in InputColorSpace.allCases {
            let gray = space.toWorking * SIMD3(repeating: 0.18)
            for c in 0..<3 { XCTAssertEqual(gray[c], 0.18, accuracy: 1e-4, space.title) }
        }
        let red = InputColorSpace.hlgRec2020.toWorking * SIMD3(1, 0, 0)
        XCTAssertGreaterThan(red.x, 1.5)
        XCTAssertLessThan(red.y, 0)
    }
}
