import CoreImage
import simd

extension FilmModel {
    /// One slide layer's characteristic curve: the negative's with the exposure reversed.
    package static func slideDyeAmount(
        logExposure: Double, gamma: Double, highlightExposure: Double, highlightWidth: Double, shadowExposure: Double,
        shadowWidth: Double
    ) -> Double {
        negativeDyeAmount(
            logExposure: -logExposure, gamma: gamma, toeExposure: -highlightExposure, toeWidth: highlightWidth,
            shoulderExposure: -shadowExposure, shoulderWidth: shadowWidth)
    }

    /// A slide in place of the negative and its print: the layers' exposure forms the dyes that are looked at (kernel
    /// `filmRender` under SLIDE_FILM).
    struct Slide: Sendable, Equatable {
        let gamma, highlightExposure, highlightWidth, shadowExposure, shadowWidth: SIMD3<Double>
        /// Per wavelength, density per unit of cyan, magenta and yellow dye.
        let dyeDensity: [SIMD3<Double>]
        /// Per wavelength, display light (linear P3) through the slide's lightest film, which displays as white: each
        /// channel sums to 1.
        let light: [SIMD3<Double>]

        init(_ slide: FilmStock.Slide) {
            gamma = slide.gamma
            highlightExposure = slide.highlightExposure
            highlightWidth = slide.highlightWidth
            shadowExposure = slide.shadowExposure
            shadowWidth = slide.shadowWidth
            dyeDensity = slide.dyeDensity
            let clear = Self.lightThroughLightestFilm(slide)
            let white = clear.reduce(.zero, +)
            light = clear.map { $0 / white }
        }

        static func lightThroughLightestFilm(_ slide: FilmStock.Slide) -> [SIMD3<Double>] {
            let density = zip(slide.dyeDensity, slide.baseDensity).map { $1 + dot($0, slide.offset) }
            return zip(displayWeights(of: slide.light), density).map { $0 * pow(10, -$1) }
        }

        /// Per wavelength, the linear P3 light of the bare `light`, which displays as P3 white (Bradford).
        static func displayWeights(of light: FilmStock.Slide.Light) -> [SIMD3<Double>] {
            let spectral = FilmStock.Slide.wavelengths.map {
                AnalyticObserver.xyz(nanometers: $0) * PlanckianIlluminant.relativePower(nanometers: $0, kelvin: light.kelvin)
            }
            let white = ColorMath.xyz(InputColorSpace.displayP3.primaries.white)
            let adapted = ColorMath.xyzFromLinearP3.inverse * ColorMath.bradford(fromWhite: spectral.reduce(.zero, +), toWhite: white)
            return spectral.map { adapted * $0 }
        }

        /// log10 exposure relative to mid-gray → dye amounts above the lightest film.
        func dyeAmount(_ logE: SIMD3<Double>) -> SIMD3<Double> {
            SIMD3(
                (0..<3).map {
                    FilmModel.slideDyeAmount(
                        logExposure: logE[$0], gamma: gamma[$0], highlightExposure: highlightExposure[$0],
                        highlightWidth: highlightWidth[$0], shadowExposure: shadowExposure[$0], shadowWidth: shadowWidth[$0])
                })
        }

        /// Dye amounts → display-linear P3, the lightest film at 1. Below 0 where the color is outside P3.
        func viewed(dyeAmount amount: SIMD3<Double>) -> SIMD3<Double> {
            zip(light, dyeDensity).reduce(.zero) { $0 + $1.0 * pow(10, -dot($1.1, amount)) }
        }

        /// A bend wider than the opposite one makes the curve turn back before it levels off: how far, as density.
        static func turnBack(_ slide: FilmStock.Slide) -> Double {
            (0..<3).map { c in
                let difference = slide.highlightWidth[c] - slide.shadowWidth[c]
                guard difference != 0 else { return 0 }
                let crossing = (slide.highlightExposure[c] - slide.shadowExposure[c]) / abs(difference)
                return slide.gamma[c] * abs(difference) * FilmModel.softplus(-crossing)
            }.max() ?? 0
        }
    }
}
