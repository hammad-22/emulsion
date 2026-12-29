extension FilmStock {
    /// How the finished print or slide is looked at (MOV-214): the surround it is adapted from, then the stray light over
    /// it. The defaults change nothing. Cinema values await a comparison with real film (MOV-5).
    public struct Viewing: Codable, Sendable, Equatable {
        /// Constant stray light, as a share of the print's white.
        public var flareAmbient: Double
        /// Light the picture itself scatters over the frame, as a share of its mean luminance.
        public var flareSceneMean: Double
        /// Exponent on luminance that adapts the picture to the viewer's surround: below 1 from a darker room to a
        /// lighter one.
        public var surroundGamma: Double

        public init(flareAmbient: Double = 0, flareSceneMean: Double = 0, surroundGamma: Double = 1) {
            self.flareAmbient = flareAmbient
            self.flareSceneMean = flareSceneMean
            self.surroundGamma = surroundGamma
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                flareAmbient: try c.decodeIfPresent(Double.self, forKey: .flareAmbient) ?? 0,
                flareSceneMean: try c.decodeIfPresent(Double.self, forKey: .flareSceneMean) ?? 0,
                surroundGamma: try c.decodeIfPresent(Double.self, forKey: .surroundGamma) ?? 1)
        }
    }
}
