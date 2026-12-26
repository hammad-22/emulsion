import simd

extension FilmStock {
    /// Photo paper: single-pass dye curves (cyan, magenta, yellow) over a white base, as `emulsion-fit paper` reports
    /// them. Never put a datasheet's reflection densities here: they already include the light's internal bounces.
    public struct Reflection: Codable, Sendable, Equatable {
        /// Each dye curve's slope at its center, dye amount per log10 print exposure.
        public var gamma: SIMD3<Double>
        /// Each dye's largest amount.
        public var dyeRange: SIMD3<Double>
        /// Richards shape of each dye's curve (1 = symmetric logistic).
        public var shape: SIMD3<Double>
        /// Single-pass density per unit dye: rows red, green, blue; columns cyan, magenta, yellow. Rows needn't sum to 1.
        public var dyeDensity: simd_double3x3
        /// The bare base's reflectance to red, green and blue light.
        public var baseReflectance: SIMD3<Double>
        /// Light reflected off the surface, never entering the paper: low for glossy, higher for matte.
        public var surfaceReflectance: Double

        public init(
            gamma: SIMD3<Double>, dyeRange: SIMD3<Double>, shape: SIMD3<Double>, dyeDensity: simd_double3x3,
            baseReflectance: SIMD3<Double>, surfaceReflectance: Double
        ) {
            self.gamma = gamma
            self.dyeRange = dyeRange
            self.shape = shape
            self.dyeDensity = dyeDensity
            self.baseReflectance = baseReflectance
            self.surfaceReflectance = surfaceReflectance
        }

        private enum CodingKeys: String, CodingKey {
            case gamma, dyeRange, shape, dyeDensity, baseReflectance, surfaceReflectance
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            gamma = try c.decode(SIMD3<Double>.self, forKey: .gamma)
            dyeRange = try c.decode(SIMD3<Double>.self, forKey: .dyeRange)
            shape = try c.decode(SIMD3<Double>.self, forKey: .shape)
            dyeDensity = try c.decodeMatrix(forKey: .dyeDensity)
            baseReflectance = try c.decode(SIMD3<Double>.self, forKey: .baseReflectance)
            surfaceReflectance = try c.decode(Double.self, forKey: .surfaceReflectance)
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(gamma, forKey: .gamma)
            try c.encode(dyeRange, forKey: .dyeRange)
            try c.encode(shape, forKey: .shape)
            try c.encodeMatrix(dyeDensity, forKey: .dyeDensity)
            try c.encode(baseReflectance, forKey: .baseReflectance)
            try c.encode(surfaceReflectance, forKey: .surfaceReflectance)
        }
    }
}
