import EmulsionCore
import Foundation
import simd

/// How a stock prints neutral light through the engine: whether gray stays gray, and whether more light always gives more
/// density on the negative and a brighter print.
struct GrayScale: Codable, Sendable, Equatable {
    /// The range neutrality is judged over; beyond it the print is close to black or white.
    static let neutralStops = -6.0...5.0
    static let neutralStep = 0.5
    static let risingStops = -8.0...8.0
    static let risingStep = 0.1

    /// Largest distance of printed mid-gray from the stock's `middleGrayOut` on any channel, display-linear.
    let midGrayError: Double
    /// Largest R, G, B spread over `neutralStops`, display-linear, and where it is.
    let largestSpread: Double
    let largestSpreadStops: Double
    /// Smallest rise from one `risingStep` to the next over `risingStops`, on any layer or channel.
    let smallestDyeAmountRise: Double
    let smallestPrintingDensityRise: Double
    let smallestPrintRise: Double

    init(_ model: FilmModel) {
        func printed(_ stops: Double) -> SIMD3<Double> { model.printLight(SIMD3(repeating: 0.18 * pow(2, stops))) }
        let midGray = printed(0) - SIMD3(repeating: model.middleGrayOut)
        midGrayError = simd_reduce_max(simd_abs(midGray))

        let spreads = Self.stops(Self.neutralStops, step: Self.neutralStep).map { stops in
            let gray = printed(stops)
            return (stops: stops, spread: gray.max() - gray.min())
        }
        let worst = spreads.max { $0.spread < $1.spread }
        largestSpread = worst?.spread ?? .infinity
        largestSpreadStops = worst?.stops ?? 0

        let rising = Self.stops(Self.risingStops, step: Self.risingStep)
        let amounts = rising.map { model.negativeDyeAmount(SIMD3(repeating: $0 * log10(2))) }
        smallestDyeAmountRise = Self.smallestRise(amounts)
        smallestPrintingDensityRise = Self.smallestRise(amounts.map { model.printingDensity * $0 })
        smallestPrintRise = Self.smallestRise(rising.map(printed))
    }

    private static func stops(_ range: ClosedRange<Double>, step: Double) -> [Double] {
        let count = Int(((range.upperBound - range.lowerBound) / step).rounded())
        return (0...count).map { range.lowerBound + Double($0) * step }
    }

    private static func smallestRise(_ values: [SIMD3<Double>]) -> Double {
        zip(values, values.dropFirst()).map { ($1 - $0).min() }.min() ?? -.infinity
    }
}
