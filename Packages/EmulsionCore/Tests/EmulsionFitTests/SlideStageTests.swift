import Foundation
import Testing
import simd

@testable import EmulsionCore
@testable import EmulsionFit

/// The engine's slide (`FilmModel.Slide`) against this module's fits; synthetic dyes only.
struct SlideStageTests {
    private static func engineSlide() -> FilmModel.Slide {
        let bins = SlideFilmTests.dyeSet(base: SlideFilmTests.flatBase).resampled(onto: FilmStock.Slide.wavelengths)
        let curves = SlideFilmTests.trueCurves
        func vector(_ value: (SlideCurveFit) -> Double) -> SIMD3<Double> { SIMD3(curves.map(value)) }
        let dyes = FilmStock.Slide.wavelengths.indices.map { i in SIMD3(bins.dyes.map { $0[i] }) }
        return FilmModel.Slide(
            FilmStock.Slide(
                offset: vector(\.offset), gamma: vector(\.gamma), highlightExposure: vector(\.highlightExposure),
                highlightWidth: vector(\.highlightWidth), shadowExposure: vector(\.shadowExposure), shadowWidth: vector(\.shadowWidth),
                dyeDensity: dyes, baseDensity: bins.minimumDensity))
    }

    @Test(arguments: [-3.0, -1, 0, 0.5, 2])
    func engineCurveIsTheFittedCurve(_ x: Double) {
        let amount = Self.engineSlide().dyeAmount(SIMD3(repeating: x))
        for (c, curve) in SlideFilmTests.trueCurves.enumerated() { #expect(abs(amount[c] - curve.amount(at: x)) < 1e-12) }
    }
}
