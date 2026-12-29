/// Slide (reversal) film, as `emulsion-fit slide` reports it: dye curves that fall with exposure, and the dyes' and
/// base's densities at the wavelengths it is viewed through.
extension FilmStock {
    public struct Slide: Codable, Sendable, Equatable {
        /// The wavelengths a slide is seen through, nm (docs/CONSTANTS.md, "SlideViewing").
        package static let wavelengths = Array(stride(from: firstWavelength, through: lastWavelength, by: wavelengthStep))
        package static let firstWavelength = 400.0
        package static let lastWavelength = 700.0
        package static let wavelengthStep = 20.0

        /// Each dye's amount far above `highlightExposure` (cyan, magenta, yellow), relative to `baseDensity`.
        public var offset: SIMD3<Double>
        /// Straight-line slope, dye amount lost per log10 exposure.
        public var gamma: SIMD3<Double>
        /// Where the straight line reaches clear film, log10 exposure relative to mid-gray.
        public var highlightExposure: SIMD3<Double>
        public var highlightWidth: SIMD3<Double>
        /// Where the straight line reaches the largest dye amount.
        public var shadowExposure: SIMD3<Double>
        public var shadowWidth: SIMD3<Double>
        /// Per wavelength, density per unit of cyan, magenta and yellow dye.
        public var dyeDensity: [SIMD3<Double>]
        /// Per wavelength, the density of film without image dye.
        public var baseDensity: [Double]
        public var light: Light

        public init(
            offset: SIMD3<Double>, gamma: SIMD3<Double>, highlightExposure: SIMD3<Double>, highlightWidth: SIMD3<Double>,
            shadowExposure: SIMD3<Double>, shadowWidth: SIMD3<Double>, dyeDensity: [SIMD3<Double>], baseDensity: [Double],
            light: Light = .lightTable
        ) {
            self.offset = offset
            self.gamma = gamma
            self.highlightExposure = highlightExposure
            self.highlightWidth = highlightWidth
            self.shadowExposure = shadowExposure
            self.shadowWidth = shadowWidth
            self.dyeDensity = dyeDensity
            self.baseDensity = baseDensity
            self.light = light
        }

        /// What the slide is viewed with. Assumed: a blackbody stands in for each light.
        public enum Light: String, CaseIterable, Codable, Sendable {
            case lightTable, tungstenProjector, xenonProjector

            package var kelvin: Double {
                switch self {
                case .lightTable: 5000
                case .tungstenProjector: PlanckianIlluminant.studioTungstenCCT
                case .xenonProjector: 5400
                }
            }
        }
    }
}
