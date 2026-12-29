import Foundation

/// Williams–Clapper reflection of a dyed gelatin layer on a white base, 45°/0° (docs/CONSTANTS.md, "PaperReflection").
struct PaperReflection: Sendable, Equatable {
    /// Photographic gelatin; sourced: Williams & Clapper 1953.
    static let gelatinRefractiveIndex = 1.53
    /// Assumed: no glossy value is published. It caps density at 3.0.
    static let glossySurfaceReflectance = 0.001
    /// Entries of the engine's table (MOV-213); measured error below 0.0002 D.
    static let engineTableCount = 65
    static let incidenceDegrees = 45.0
    /// Per angular range; measured: within 1e-11 of adaptive quadrature.
    private static let quadratureCount = 48
    private static let inversionTolerance = 1e-12
    private static let inversionIterationLimit = 200
    /// Past this single-pass density no light returns from the base.
    private static let deepestSinglePassDensity = 64.0

    let refractiveIndex: Double
    /// First-surface light reaching the densitometer, r_s.
    let surfaceReflectance: Double
    /// Layer thicknesses crossed in and out, m.
    let directPath: Double
    /// Share of light entering at 45° and leaving at 0°, C.
    let directTransmission: Double
    private let internalPaths: [Double]
    private let internalWeights: [Double]

    init(
        refractiveIndex: Double = Self.gelatinRefractiveIndex, surfaceReflectance: Double = Self.glossySurfaceReflectance
    ) {
        precondition(refractiveIndex > 1, "the layer must be denser than air")
        precondition((0..<1).contains(surfaceReflectance), "surfaceReflectance must be in 0..<1")
        self.refractiveIndex = refractiveIndex
        self.surfaceReflectance = surfaceReflectance
        let n = refractiveIndex
        let incidence = Self.incidenceDegrees * .pi / 180
        directPath = 1 + 1 / cos(asin(sin(incidence) / n))
        directTransmission =
            (1 - Self.fresnelReflectance(cosine: cos(incidence), from: 1, into: n))
            * (1 - Self.fresnelReflectance(cosine: 1, from: 1, into: n)) / (n * n)

        // Squared substitutions put the nodes where the integrand bends: grazing light and the critical angle.
        let criticalCosine = (1 - 1 / (n * n)).squareRoot()
        let rule = GaussLegendre.rule(count: Self.quadratureCount)
        var paths: [Double] = []
        var weights: [Double] = []
        for (s, weight) in zip(rule.nodes, rule.weights) {
            let cosine = criticalCosine * s * s
            paths.append(2 / cosine)
            weights.append(weight * 2 * criticalCosine * s * 2 * cosine)
        }
        for (s, weight) in zip(rule.nodes, rule.weights) {
            let cosine = criticalCosine + (1 - criticalCosine) * s * s
            paths.append(2 / cosine)
            weights.append(
                weight * 2 * (1 - criticalCosine) * s * 2 * cosine * Self.fresnelReflectance(cosine: cosine, from: n, into: 1))
        }
        internalPaths = paths
        internalWeights = weights
    }

    /// Unpolarized; 1 past the critical angle.
    static func fresnelReflectance(cosine: Double, from n1: Double, into n2: Double) -> Double {
        let sine = n1 / n2 * (1 - cosine * cosine).squareRoot()
        guard sine < 1 else { return 1 }
        let refracted = (1 - sine * sine).squareRoot()
        let perpendicular = (n1 * cosine - n2 * refracted) / (n1 * cosine + n2 * refracted)
        let parallel = (n2 * cosine - n1 * refracted) / (n2 * cosine + n1 * refracted)
        return (perpendicular * perpendicular + parallel * parallel) / 2
    }

    /// r(t): share of the base's diffuse light the surface sends back down, after crossing the layer twice.
    func internalReflectance(transmittance: Double) -> Double {
        guard transmittance > 0 else { return 0 }
        return internalReflectance(singlePassDensity: -log10(transmittance)).value
    }

    private func internalReflectance(singlePassDensity: Double) -> (value: Double, slope: Double) {
        let depth = M_LN10 * singlePassDensity
        var value = 0.0
        var slope = 0.0
        for i in internalPaths.indices {
            let light = internalWeights[i] * exp(-depth * internalPaths[i])
            value += light
            slope -= M_LN10 * internalPaths[i] * light
        }
        return (value, slope)
    }

    /// Reflectance and its slope per unit density; below zero density ln R continues straight, so solvers can cross it.
    func response(singlePassDensity: Double, baseReflectance: Double) -> (reflectance: Double, slope: Double) {
        let density = max(singlePassDensity, 0)
        let diffuse = internalReflectance(singlePassDensity: density)
        let gain = 1 / (1 - baseReflectance * diffuse.value)
        let body = directTransmission * baseReflectance * pow(10, -directPath * density) * gain
        let reflectance = surfaceReflectance + body
        let slope = body * (baseReflectance * diffuse.slope * gain - directPath * M_LN10)
        guard singlePassDensity < 0 else { return (reflectance, slope) }
        let extended = reflectance * exp(slope / reflectance * singlePassDensity)
        return (extended, slope / reflectance * extended)
    }

    func density(singlePassDensity: Double, baseReflectance: Double) -> Double {
        -log10(response(singlePassDensity: singlePassDensity, baseReflectance: baseReflectance).reflectance)
    }

    /// Inverse of `density(singlePassDensity:baseReflectance:)`: Newton's method kept inside a bracket.
    func singlePassDensity(forDensity density: Double, baseReflectance: Double) throws(PaperPrintError) -> Double {
        let base = response(singlePassDensity: 0, baseReflectance: baseReflectance)
        let baseDensity = -log10(base.reflectance)
        if density <= baseDensity { return -(density - baseDensity) * M_LN10 * base.reflectance / base.slope }

        var low = 0.0
        var high = 1.0
        while self.density(singlePassDensity: high, baseReflectance: baseReflectance) < density {
            low = high
            high *= 2
            guard high <= Self.deepestSinglePassDensity else {
                throw .densityOutOfReach(density, surfaceReflectance: surfaceReflectance)
            }
        }
        var estimate = (low + high) / 2
        for _ in 0..<Self.inversionIterationLimit {
            let current = response(singlePassDensity: estimate, baseReflectance: baseReflectance)
            let error = -log10(current.reflectance) - density
            if abs(error) <= Self.inversionTolerance { return estimate }
            if error < 0 { low = estimate } else { high = estimate }
            let next = estimate + error * M_LN10 * current.reflectance / current.slope
            estimate = next > low && next < high ? next : (low + high) / 2
        }
        throw .densityOutOfReach(density, surfaceReflectance: surfaceReflectance)
    }

    /// The bare base's reflectance ρ that shows `density` through undyed gelatin.
    func baseReflectance(forMinimumDensity density: Double) throws(PaperPrintError) -> Double {
        let body = pow(10, -density) - surfaceReflectance
        let base = body / (directTransmission + body * internalReflectance(transmittance: 1))
        guard base > 0, base <= 1 else { throw .impossibleBase(minimumDensity: density, baseReflectance: base) }
        return base
    }

    /// r(t) at evenly spaced u = 1 − √(1 − t), for linear interpolation in u.
    func internalReflectanceTable(count: Int = Self.engineTableCount) -> [Double] {
        precondition(count > 1, "a table needs at least two entries")
        return (0..<count).map { i in
            let remaining = 1 - Double(i) / Double(count - 1)
            return internalReflectance(transmittance: 1 - remaining * remaining)
        }
    }
}
