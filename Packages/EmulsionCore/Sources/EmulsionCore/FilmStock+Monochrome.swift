/// Black-and-white film and the paper it is printed on (MOV-222): one emulsion layer, so one curve and no dyes.
extension FilmStock {
    public struct Monochrome: Codable, Sendable, Equatable {
        /// The layer's exposure per unit of linear Display P3 red, green and blue: none negative, summing to 1. A lens filter
        /// is part of the weights, fitted with it.
        public var weights: SIMD3<Double>
        /// Straight-line slope, density per log10 exposure.
        public var gamma: Double
        /// Where the straight line meets zero density, log10 exposure relative to mid-gray.
        public var toeExposure: Double
        public var toeWidth: Double
        /// Where the straight line meets the shoulder's plateau.
        public var shoulderExposure: Double
        public var shoulderWidth: Double
        public var paper: Paper

        public init(
            weights: SIMD3<Double>, gamma: Double, toeExposure: Double, toeWidth: Double, shoulderExposure: Double,
            shoulderWidth: Double, paper: Paper
        ) {
            self.weights = weights
            self.gamma = gamma
            self.toeExposure = toeExposure
            self.toeWidth = toeWidth
            self.shoulderExposure = shoulderExposure
            self.shoulderWidth = shoulderWidth
            self.paper = paper
        }

        /// Silver paper, seen by reflected light. White is the blank paper.
        public struct Paper: Codable, Sendable, Equatable {
            /// Reflection density span above the blank paper.
            public var densityRange: Double
            /// Richards shape of the curve (1 = symmetric logistic).
            public var shape: Double
            /// The contrast grade as its ISO range number R (ISO 6846): 100 × the log10 exposure from near white to near
            /// black. Lower is harder.
            public var isoRange: Double

            public init(densityRange: Double, shape: Double, isoRange: Double) {
                self.densityRange = densityRange
                self.shape = shape
                self.isoRange = isoRange
            }
        }
    }
}
