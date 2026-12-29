/// Dye amounts from three integral densities, for any dye set (docs/CONSTANTS.md, "NegativeDyeSet").
enum DyeAmountSolver {
    /// Newton tolerance, density, and step limit (it converges in a handful from the last sample).
    static let convergenceTolerance = 1e-10
    static let iterationLimit = 50

    /// `evaluate` returns the densities above minimum and ∂D_i/∂c_k (rows channels, columns dyes).
    static func solve(
        target: [Double], from start: [Double], evaluate: ([Double]) -> (densities: [Double], jacobian: [[Double]])
    ) throws(DyeSetError) -> [Double] {
        var amounts = start
        var steps = 0
        while true {
            let current = evaluate(amounts)
            let residual = zip(current.densities, target).map { $0 - $1 }
            if residual.maxAbs <= convergenceTolerance { return amounts }
            let columns = amounts.indices.map { k in current.jacobian.map { $0[k] } }
            guard steps < iterationLimit,
                let step = NormalEquations.solveLeastSquares(columns: columns, rhs: residual.map { -$0 })
            else { throw .dyeAmountsDidNotConverge(target: target, residual: residual.maxAbs) }
            amounts = zip(amounts, step).map { $0 + $1 }
            steps += 1
        }
    }
}
