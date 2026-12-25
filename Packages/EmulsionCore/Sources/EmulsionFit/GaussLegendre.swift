import Foundation

/// Gauss–Legendre quadrature on [0, 1].
enum GaussLegendre {
    private static let newtonIterationLimit = 100
    private static let newtonTolerance = 1e-15

    /// Newton's method on the Legendre polynomial from the Chebyshev estimate of each root.
    static func rule(count: Int) -> (nodes: [Double], weights: [Double]) {
        precondition(count > 0, "a quadrature rule needs at least one node")
        var nodes: [Double] = []
        var weights: [Double] = []
        for i in 0..<count {
            var x = cos(.pi * (Double(i) + 0.75) / (Double(count) + 0.5))
            for _ in 0..<newtonIterationLimit {
                let (value, derivative) = legendre(order: count, at: x)
                let step = value / derivative
                x -= step
                if abs(step) <= newtonTolerance { break }
            }
            let derivative = legendre(order: count, at: x).derivative
            nodes.append((1 - x) / 2)
            weights.append(1 / ((1 - x * x) * derivative * derivative))
        }
        return (nodes, weights)
    }

    private static func legendre(order: Int, at x: Double) -> (value: Double, derivative: Double) {
        var previous = 1.0
        var current = x
        for k in stride(from: 2, through: order, by: 1) {
            let next = (Double(2 * k - 1) * x * current - Double(k - 1) * previous) / Double(k)
            previous = current
            current = next
        }
        return (current, Double(order) * (x * current - previous) / (x * x - 1))
    }
}
