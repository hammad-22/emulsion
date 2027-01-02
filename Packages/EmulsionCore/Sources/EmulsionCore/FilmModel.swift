import Foundation
import simd

/// Emulsion's look as a photochemical system rather than a curve or LUT:
///
///   scene light ─▶ negative layers (sensitivity crosstalk) ─▶ characteristic curves → dye amounts
///               ─▶ printing density (dye amounts through the printing-density matrix)
///               ─▶ print exposure through the negative (printer lights)
///               ─▶ print H&D curves → print dye density (approximate dye crosstalk)
///               ─▶ viewing: light = 10^−density, paper white at 1, then the stock's surround and flare (`viewed`)
///
/// A stock with a `reflection` block prints on photo paper instead of print film (`Paper`): the last two steps become
/// its dye curves and the light it reflects. A stock with a `slide` block has no negative and no print (`Slide`): the
/// layers' exposure forms the dyes that are looked at. One with a `monochrome` block is black-and-white film
/// (`isMonochrome`): a single exposure, density and reflectance.
///
/// All math is in linear Display P3 scene light and log10 exposure / optical density. The
/// Metal kernel `filmSystem` implements the same equations; this Swift mirror is used to
/// calibrate the printer lights and to verify the kernel numerically.
public struct FilmModel: Sendable, Equatable {
    /// Layer spectral overlap as a fixed 3×3 mix. Rows sum to 1, so neutral exposure stays
    /// neutral before the curves. The small negative terms reduce crosstalk to keep colors clean;
    /// this is a fitted basis change, not a model of density-dependent interimage (DIR) effects.
    /// Strongly saturated light can drive a layer's exposure negative, which is clamped.
    public let sensitivity: simd_double3x3
    /// `sensitivity.inverse`, computed once: it carries a change of layer exposure back to light.
    let inverseSensitivity: simd_double3x3

    /// Negative characteristic curves, per layer (red-, green-, blue-sensitive), as dye amount above
    /// minimum density against log10 exposure x relative to mid-gray (`negativeDyeAmount`): zero far
    /// below the toe, a straight line of slope `negativeGamma` between toe and shoulder, flat far above
    /// the shoulder. A toe-and-shoulder form fitted to datasheet dye amounts (Approximated; see
    /// docs/ENGINE.md, "Fitting stocks", for how closely it follows them).
    public let negativeGamma: SIMD3<Double>
    public let negativeToeExposure: SIMD3<Double>
    public let negativeToeWidth: SIMD3<Double>
    public let negativeShoulderExposure: SIMD3<Double>
    public let negativeShoulderWidth: SIMD3<Double>
    /// Printing density per unit dye: rows printing density R, G, B; columns the cyan, magenta and
    /// yellow amounts of the red-, green- and blue-sensitive layers. Its cross terms are the dyes'
    /// unwanted absorptions net of the masking couplers, as the print stock sees them.
    public let printingDensity: simd_double3x3

    /// Print stock: high contrast, deep blacks. Its densities are above paper white, which is display white.
    public let printGamma: SIMD3<Double>
    public let printRange: Double
    /// Richards shape of the print curve (1 = symmetric logistic). Below 1 the highlight toe
    /// is shorter and sharper: whites arrive cleanly and bright colors keep their chroma
    /// longer instead of being squeezed together over many stops.
    public let printShape: Double
    /// Stand-in for the print dyes' unwanted absorptions: a mix of integral densities, rows sum to 1. Approximated:
    /// hand-tuned, not measured from a print stock (docs/FILM-THEORY.md, section 7).
    public let printDyes: simd_double3x3
    /// The photo paper printed on instead of the print film above, if the stock has one.
    let paper: Paper?
    /// The slide looked at instead of the negative and print above, if the stock is one.
    let slide: Slide?
    /// The stock is black-and-white film on silver paper: every channel above carries its one layer, so its print is
    /// neutral. It has its own kernels (`Kernels.monochromePrint`).
    let isMonochrome: Bool

    /// What the picture is looked at on.
    enum Medium: String { case film, paper, slide, silverPaper }
    var medium: Medium {
        if isMonochrome { return .silverPaper }
        if slide != nil { return .slide }
        return paper == nil ? .film : .paper
    }
    /// false for a slide: nothing to export as a negative, and no print to correct a rating in.
    var hasNegative: Bool { slide == nil }
    /// The negative and print can be exported apart: color only so far.
    var exportsNegative: Bool { hasNegative && !isMonochrome }

    /// Highlight chroma retention (the one non-physical step). Per-layer shoulders flatten bright saturated light (neon,
    /// stage lights) far faster than its brightness warrants, so from `retentionOnsetStops` the result blends toward a
    /// ratio-preserving rendering through the same neutral response, which `retentionWhiteStops` turns to white.
    /// Artistic; see docs/ENGINE.md, "Retention fade" (MOV-99).
    public let highlightChromaRetention: Double

    /// Scene mid-gray (18%) is timed to this display-linear value on every channel, before `viewed`.
    public let middleGrayOut: Double

    /// The light the negative is balanced for (kelvin), or nil: RAW photos then develop at this white balance unless
    /// the user sets one (`Adjustments.developWhiteBalance`).
    let colorBalanceKelvin: Double?

    /// The green layer's share of the red layer's halation (`Halation.layerReturn`): the stock's, else
    /// `Halation.defaultGreenShare`.
    let halationGreenShare: Double

    /// How the print or slide is looked at (`viewed`).
    var viewing: FilmStock.Viewing

    /// Printer lights (log10 print exposure per channel) solved for a neutral mid-gray. A slide has none: they lower its
    /// layers' log exposure, as filters on the camera would.
    public private(set) var printerLights = SIMD3<Double>(repeating: 0)

    /// Validates `stock` and times the print for it. Throws `EmulsionError.invalidStock`
    /// when a parameter is out of range or the printer lights can't time mid-gray.
    public init(stock: FilmStock) throws(EmulsionError) {
        try Self.validate(stock)
        if let film = stock.monochrome {
            isMonochrome = true
            sensitivity = simd_double3x3(rows: [film.weights, film.weights, film.weights])
            // Three equal rows have no inverse. The identity gives neutral light for a neutral exposure, all this film needs.
            inverseSensitivity = matrix_identity_double3x3
            negativeGamma = SIMD3(repeating: film.gamma)
            negativeToeExposure = SIMD3(repeating: film.toeExposure)
            negativeToeWidth = SIMD3(repeating: film.toeWidth)
            negativeShoulderExposure = SIMD3(repeating: film.shoulderExposure)
            negativeShoulderWidth = SIMD3(repeating: film.shoulderWidth)
            printingDensity = matrix_identity_double3x3
            printGamma = SIMD3(repeating: Self.printGamma(of: film.paper))
            printRange = film.paper.densityRange
            printShape = film.paper.shape
            printDyes = matrix_identity_double3x3
        } else {
            isMonochrome = false
            sensitivity = stock.negative.sensitivity
            inverseSensitivity = stock.negative.sensitivity.inverse
            negativeGamma = stock.negative.gamma
            negativeToeExposure = stock.negative.toeExposure
            negativeToeWidth = stock.negative.toeWidth
            negativeShoulderExposure = stock.negative.shoulderExposure
            negativeShoulderWidth = stock.negative.shoulderWidth
            printingDensity = stock.negative.printingDensity
            printGamma = stock.print.gamma
            printRange = stock.print.densityRange
            printShape = stock.print.shape
            printDyes = stock.print.dyes
        }
        paper = stock.print.reflection.map(Paper.init)
        slide = stock.slide.map(Slide.init)
        highlightChromaRetention = stock.rendering.highlightChromaRetention
        middleGrayOut = stock.rendering.middleGrayOut
        colorBalanceKelvin = stock.colorBalanceKelvin
        halationGreenShare = stock.rendering.halationGreenShare ?? Halation.defaultGreenShare
        viewing = stock.viewing ?? FilmStock.Viewing()
        calibrate()
        try validateCalibration()
    }

    // MARK: Equations

    static func logistic(_ x: Double) -> Double { 1 / (1 + exp(-x)) }

    /// log(1 + eˣ) in a form that doesn't overflow far above zero. Far below zero it returns exactly 0 once e⁻|ˣ| is
    /// under machine epsilon (x below about −36.7 here, −16.6 in the Float kernel).
    static func softplus(_ x: Double) -> Double { max(x, 0) + log(1 + exp(-abs(x))) }

    /// One layer's characteristic curve: log10 exposure (relative to mid-gray) → dye amount above minimum density.
    package static func negativeDyeAmount(
        logExposure: Double, gamma: Double, toeExposure: Double, toeWidth: Double, shoulderExposure: Double, shoulderWidth: Double
    ) -> Double {
        gamma
            * (toeWidth * softplus((logExposure - toeExposure) / toeWidth)
                - shoulderWidth * softplus((logExposure - shoulderExposure) / shoulderWidth))
    }

    /// log10 scene exposure (per layer, relative to mid-gray) → dye amounts (cyan, magenta, yellow).
    public func negativeDyeAmount(_ logE: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(
            (0..<3).map {
                Self.negativeDyeAmount(
                    logExposure: logE[$0], gamma: negativeGamma[$0], toeExposure: negativeToeExposure[$0],
                    toeWidth: negativeToeWidth[$0], shoulderExposure: negativeShoulderExposure[$0],
                    shoulderWidth: negativeShoulderWidth[$0])
            })
    }

    /// log10 scene exposure (per layer, relative to mid-gray) → printing density above minimum density.
    func negativePrintingDensity(_ logE: SIMD3<Double>) -> SIMD3<Double> { printingDensity * negativeDyeAmount(logE) }

    /// log10 print exposure → print density above paper white (before dye cross-absorption).
    public func printDensity(_ logP: SIMD3<Double>) -> SIMD3<Double> {
        let k = 4 * printGamma / printRange
        return SIMD3((0..<3).map { printRange * pow(Self.logistic(k[$0] * logP[$0]), 1 / printShape) })
    }

    /// Scene-linear Display P3 → display-linear Display P3 (before gamut mapping).
    /// `lights` adds user printer lights (log10) to the calibrated ones.
    public func render(_ scene: SIMD3<Double>, lights: SIMD3<Double> = .zero, saturation: Double = 1) -> SIMD3<Double> {
        render(scene, lights: lights, saturation: saturation, glow: .zero, layerReturn: .zero)
    }

    /// `render` with halation, as the film kernels apply it. `glow` is the halation glow at the exposure of `scene`
    /// (the kernels' G·2^EV) and `k` the light returned per layer: each layer is exposed to
    /// `Halation.exposureWithHalation`, and highlight chroma retention sees the light with that change. `rating` is the
    /// rating's `ratingPrinterLights`.
    func render(
        _ scene: SIMD3<Double>, lights: SIMD3<Double> = .zero, saturation: Double = 1, glow: SIMD3<Double>,
        layerReturn k: SIMD3<Double>, rating: SIMD3<Double> = .zero
    ) -> SIMD3<Double> {
        viewed(printLight(scene, lights: lights, saturation: saturation, glow: glow, layerReturn: k, rating: rating))
    }

    /// The light of the print or slide itself, which its timing is set on: `render` before `viewed`.
    package func printLight(
        _ scene: SIMD3<Double>, lights: SIMD3<Double> = .zero, saturation: Double = 1, glow: SIMD3<Double> = .zero,
        layerReturn k: SIMD3<Double> = .zero, rating: SIMD3<Double> = .zero
    ) -> SIMD3<Double> {
        let (light, halated) = exposeLayers(scene, saturation: saturation, glow: glow, layerReturn: k)
        let print = system(logExposure: Self.logExposure(halated), lights: lights + rating)
        return retained(print, light: light, lights: lights, rating: rating)
    }

    /// The print `perLayer` of `light` (what the layers saw) with highlight chroma retention, which black and white has no
    /// use for.
    func retained(
        _ perLayer: SIMD3<Double>, light s: SIMD3<Double>, lights: SIMD3<Double>, rating: SIMD3<Double> = .zero
    ) -> SIMD3<Double> {
        guard !isMonochrome else { return perLayer }
        let m = max(s.max(), Self.layerExposureFloor)
        let stops = log2(m / 0.18)
        let white = Self.retentionWhiteShare(stops: stops)
        let w = Self.retentionWeight(amount: highlightChromaRetention, stops: stops)
        guard w > 0 else { return perLayer }
        let neutral = timedNeutral(s, brightest: m, lights: lights, rating: rating)
        let ratioPreserving = s / m * neutral
        let target = ratioPreserving + (neutral - ratioPreserving) * white
        return perLayer + (target - perLayer) * w
    }

    /// Over this band of saturation (1 − weakest ÷ brightest channel) the user's timing leaves retention's neutral. Saturated
    /// light would multiply it, which leaves visible steps on highly rated stocks. Artistic (docs/ENGINE.md, "Print timing").
    static let retentionTimingSaturation = 0.25...0.75

    /// Retention's neutral for `light`, whose brightest channel is `m`: gray without the user's printer `lights`. With them,
    /// near-neutral light colors it by the ratio they change the film's own print of `m` by, so retention leaves the timing
    /// of bright neutrals alone.
    private func timedNeutral(
        _ light: SIMD3<Double>, brightest m: Double, lights: SIMD3<Double>, rating: SIMD3<Double>
    ) -> SIMD3<Double> {
        let logExposure = layerLogExposure(SIMD3(repeating: m))
        let timed = system(logExposure: logExposure, lights: lights + rating)
        let gray = SIMD3(repeating: timed.y)
        let band = Self.retentionTimingSaturation
        let share = 1 - Self.smoothstep(band.lowerBound, band.upperBound, (m - light.min()) / m)
        guard share > 0, lights != .zero else { return gray }
        let untimed = system(logExposure: logExposure, lights: rating)
        return gray + (timed * untimed.y / untimed - gray) * share
    }

    /// What the layers receive from `scene` (kernel `exposeLayers`): their exposure with halation, and the light they see
    /// with the halation's change of exposure (for chroma retention).
    func exposeLayers(_ scene: SIMD3<Double>, saturation: Double, glow: SIMD3<Double>, layerReturn k: SIMD3<Double>)
        -> (light: SIMD3<Double>, exposure: SIMD3<Double>)
    {
        let light = Self.saturated(scene, saturation)
        let exposure = simd_max(sensitivity * light, .zero)
        let halated = Halation.exposureWithHalation(exposure, glow: simd_max(glow, .zero), layerReturn: k)
        let seen = Self.retentionLight(light, scene: scene, saturation: saturation)
        return (seen + inverseSensitivity * simd_max(halated - exposure, .zero), halated)
    }

    /// The light chroma retention reads for `scene`, saturated to `light`. A channel the photo has below zero (outside P3)
    /// counts as no light, as in the layers; one the Color control drives there stays, which is how raised Color looks.
    private static func retentionLight(_ light: SIMD3<Double>, scene: SIMD3<Double>, saturation: Double) -> SIMD3<Double> {
        simd_max(light, simd_min(saturated(simd_max(scene, .zero), saturation), .zero))
    }

    /// Retention rises over this band of the brightest channel's stops over mid-gray; artistic (docs/ENGINE.md).
    static let retentionOnsetStops = 1.5...4.0
    /// Over this band its target turns to the neutral print's white and its weight to 1; artistic stand-in for MOV-23.
    static let retentionWhiteStops = 6.0...9.0

    /// Share of white in retention's target at `stops` over mid-gray (kernel `filmPrint`).
    static func retentionWhiteShare(stops: Double) -> Double {
        smoothstep(retentionWhiteStops.lowerBound, retentionWhiteStops.upperBound, stops)
    }

    /// Retention's weight at `stops` for a stock's `amount`: the onset, then rising to 1 with the white share.
    static func retentionWeight(amount: Double, stops: Double) -> Double {
        let onset = amount * smoothstep(retentionOnsetStops.lowerBound, retentionOnsetStops.upperBound, stops)
        return onset + (1 - onset) * retentionWhiteShare(stops: stops)
    }

    /// Display P3 luminance weights (the Color control saturates about this luminance).
    static let p3Luminance = SIMD3<Double>(0.2289746, 0.6917385, 0.0792869)

    static func saturated(_ scene: SIMD3<Double>, _ saturation: Double) -> SIMD3<Double> {
        let y = dot(scene, Self.p3Luminance)
        return SIMD3(repeating: y) + (scene - SIMD3(repeating: y)) * saturation
    }

    /// log10 of layer exposure `exposure` relative to mid-gray.
    static func logExposure(_ exposure: SIMD3<Double>) -> SIMD3<Double> {
        let clamped = simd_max(exposure, SIMD3(repeating: layerExposureFloor))
        return SIMD3((0..<3).map { log10(clamped[$0] / 0.18) })
    }

    /// The layers' log10 exposure relative to mid-gray for scene light `scene`.
    func layerLogExposure(_ scene: SIMD3<Double>) -> SIMD3<Double> { Self.logExposure(sensitivity * scene) }

    static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    /// The smallest layer exposure (scene-linear) the chain uses: black and the exposures the sensitivity crosstalk drives
    /// negative are clamped to it, so log10 stays finite. The kernels clamp to the same 1e-7 (`logExposure`).
    static let layerExposureFloor = 1e-7
    /// The lowest log10 exposure relative to mid-gray a layer can see: `layerExposureFloor` (about −20.8 stops).
    static let minimumLogExposure = log10(layerExposureFloor / 0.18)
    /// The highest log10 exposure relative to mid-gray a stock must stay well behaved to: +6 (about +20 stops), beyond any
    /// exposure the pipeline produces (scene values above mid-gray plus the largest exposure edit).
    static let maximumLogExposure = 6.0

    /// The photochemical chain from the layers' log exposure.
    func system(logExposure: SIMD3<Double>, lights: SIMD3<Double>) -> SIMD3<Double> {
        if let slide { return slide.viewed(dyeAmount: slide.dyeAmount(logExposure - printerLights - lights)) }
        return printed(density: negativePrintingDensity(logExposure), lights: lights)
    }

    /// The print of a negative of printing density `dNeg` above its minimum.
    func printed(density dNeg: SIMD3<Double>, lights: SIMD3<Double>) -> SIMD3<Double> {
        // More negative density → less light reaches the print.
        let logP = printerLights + lights - dNeg
        if let paper { return paper.printed(logExposure: logP) }
        let dPrint = printDyes * printDensity(logP)
        return SIMD3((0..<3).map { pow(10, -dPrint[$0]) })
    }

    /// The printer lights (log10, added to the calibrated ones) that print a negative rated `stops` from box speed
    /// (`Adjustments.ratingStops`) as the box-speed negative prints mid-gray. The negative gets 2^stops times the light,
    /// so mid-gray sits at log10 exposure stops·log10 2 and its printing density changes by
    /// ΔD_c = D_c(stops·log10 2) − D_c(0); the lights move by the same ΔD_c, so logP = lights − D is unchanged at
    /// mid-gray, exactly, on every channel. Modeled: a thinner negative printed with less light. Push-processing
    /// contrast changes are not (no source; docs/FILM-THEORY.md G-13). A slide has no print to correct it in, so its
    /// rating only changes the exposure.
    func ratingPrinterLights(stops: Double) -> SIMD3<Double> {
        guard stops != 0, hasNegative else { return .zero }
        return negativePrintingDensity(SIMD3(repeating: stops * log10(2))) - negativePrintingDensity(.zero)
    }

    /// Dyes 1.8 times as broad as the test slide's took 24.
    private static let slideSweepLimit = 100

    private var midGrayError: Double { simd_abs(printLight(SIMD3(repeating: 0.18)) - middleGrayOut).max() }

    /// Bisection range for each printer light, in log10 print exposure: far wider than any printable timing.
    private static let printerLightBracket = 4.0

    /// Time the print: solve printer lights so 18% gray prints neutral at `middleGrayOut`.
    /// Dye cross-absorption couples channels, so iterate the per-channel solves. A slide's couple more than a print's, so
    /// it goes on until mid-gray is right.
    private mutating func calibrate() {
        printerLights = .zero
        for _ in 0..<(hasNegative ? 8 : Self.slideSweepLimit) {
            if !hasNegative, midGrayError < Self.calibrationTolerance / 1000 { break }
            for c in 0..<3 {
                var lo = -Self.printerLightBracket
                var hi = Self.printerLightBracket
                for _ in 0..<60 {
                    let mid = (lo + hi) / 2
                    var trial = printerLights
                    trial[c] = mid
                    var model = self
                    model.printerLights = trial
                    // More print exposure → denser print → darker.
                    if model.printLight(SIMD3(repeating: 0.18))[c] > middleGrayOut { lo = mid } else { hi = mid }
                }
                printerLights[c] = (lo + hi) / 2
            }
        }
    }
}

// MARK: Validation

extension FilmModel {
    /// How far a sensitivity or dye row sum may stray from 1 (rounding in the stock file).
    private static let rowSumTolerance = 1e-6
    /// How close the calibrated print must time mid-gray to `middleGrayOut`.
    private static let calibrationTolerance = 1e-6

    private static func validate(_ stock: FilmStock) throws(EmulsionError) {
        let negative = stock.negative
        let print = stock.print
        let rendering = stock.rendering
        let numbers =
            (negative.sensitivity.rows + negative.printingDensity.rows + print.dyes.rows
            + [
                negative.gamma, negative.toeExposure, negative.toeWidth, negative.shoulderExposure, negative.shoulderWidth,
                print.gamma,
            ])
            .flatMap { [$0.x, $0.y, $0.z] }
            + [print.densityRange, print.shape, rendering.highlightChromaRetention, rendering.middleGrayOut]
        try require(numbers.allSatisfy(\.isFinite), "every parameter must be a finite number.")
        try require(negative.gamma.min() > 0, "negative gamma must be above 0.")
        try require(negative.toeWidth.min() > 0, "negative toe width must be above 0.")
        try require(negative.shoulderWidth.min() > 0, "negative shoulder width must be above 0.")
        try require(
            all(negative.shoulderExposure .> negative.toeExposure), "each negative shoulder exposure must be above its toe exposure.")
        try requireDensityConversion(negative.printingDensity, "printing-density")
        try require(
            negative.printingDensityGamma.min() > 0,
            "each channel's printing density must rise with neutral exposure (printingDensity · gamma is "
                + "\(negative.printingDensityGamma)).")
        try requireRisingNegativeCurves(negative)
        try require(print.gamma.min() > 0, "print gamma must be above 0.")
        try require(print.densityRange > 0, "print density range must be above 0.")
        try require(print.shape > 0, "print shape must be above 0.")
        try require(rendering.middleGrayOut > 0 && rendering.middleGrayOut < 1, "middle gray out must be between 0 and 1.")
        try require(
            (0...1).contains(rendering.highlightChromaRetention), "highlight chroma retention must be between 0 and 1.")
        try requireRowsSumToOne(negative.sensitivity, "sensitivity")
        try requireRowsSumToOne(print.dyes, "print dye")
        if let kelvin = stock.colorBalanceKelvin {
            try require(
                CameraWhiteBalance.temperatureRange.contains(kelvin),
                "the color balance must be a temperature the RAW decoder accepts (\(CameraWhiteBalance.temperatureRange) K).")
        }
        if let share = stock.rendering.halationGreenShare {
            try require((0...1).contains(share), "the halation green share must be between 0 and 1.")
        }
        if let viewing = stock.viewing { try validate(viewing) }
        if let paper = print.reflection { try validate(paper) }
        if let slide = stock.slide {
            try require(print.reflection == nil, "a slide has no print, so it can't have a photo paper.")
            try validate(slide)
        }
        if let monochrome = stock.monochrome {
            try require(stock.slide == nil, "a stock can't be both a slide and black-and-white film.")
            try require(print.reflection == nil, "black-and-white film has its own paper, so it can't have a photo paper.")
            try validate(monochrome)
        }
    }

    /// The most a slide's dye curve may turn back near its ends, as density: no more than the first real sheet's curves
    /// miss it by (0.01 RMS), and at the dark end, where the film is about 3 dense.
    private static let slideTurnBackTolerance = 0.01

    private static func validate(_ slide: FilmStock.Slide) throws(EmulsionError) {
        let count = FilmStock.Slide.wavelengths.count
        try require(
            slide.dyeDensity.count == count && slide.baseDensity.count == count,
            "a slide needs its dye and base densities at \(count) wavelengths.")
        let curves = [
            slide.offset, slide.gamma, slide.highlightExposure, slide.highlightWidth, slide.shadowExposure, slide.shadowWidth,
        ]
        let vectors = curves + slide.dyeDensity
        try require(
            vectors.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite } && slide.baseDensity.allSatisfy(\.isFinite),
            "every slide parameter must be a finite number.")
        try require(slide.gamma.min() > 0, "slide gamma must be above 0.")
        try require(slide.highlightWidth.min() > 0, "slide highlight width must be above 0.")
        try require(slide.shadowWidth.min() > 0, "slide shadow width must be above 0.")
        try require(
            all(slide.highlightExposure .> slide.shadowExposure), "each slide highlight exposure must be above its shadow exposure.")
        try require(slide.dyeDensity.allSatisfy { $0.min() >= 0 }, "a slide's dye density can't be negative.")
        try require(slide.baseDensity.allSatisfy { $0 >= 0 }, "a slide's base density can't be negative.")
        let turnBack = Slide.turnBack(slide)
        try require(
            turnBack <= slideTurnBackTolerance,
            "a slide's dye curves must fall with exposure (one turns back by \(turnBack), at most \(slideTurnBackTolerance)).")
        try require(
            Slide.lightThroughLightestFilm(slide).reduce(.zero, +).min() > 0,
            "a slide's lightest film must pass red, green and blue light.")
    }

    /// Far past any room or theater (docs/FILM-THEORY.md, 5.2 and 5.3).
    private static func validate(_ viewing: FilmStock.Viewing) throws(EmulsionError) {
        try require((0..<0.25).contains(viewing.flareAmbient), "ambient flare must be from 0 to below 0.25.")
        try require((0..<0.5).contains(viewing.flareSceneMean), "scene-mean flare must be from 0 to below 0.5.")
        try require((0.5...2).contains(viewing.surroundGamma), "surround gamma must be between 0.5 and 2.")
    }

    private static func validate(_ film: FilmStock.Monochrome) throws(EmulsionError) {
        let paper = film.paper
        let numbers = [
            film.weights.x, film.weights.y, film.weights.z, film.gamma, film.toeExposure, film.toeWidth, film.shoulderExposure,
            film.shoulderWidth, paper.densityRange, paper.shape, paper.isoRange,
        ]
        try require(numbers.allSatisfy(\.isFinite), "every black-and-white parameter must be a finite number.")
        try require(film.weights.min() >= 0, "black-and-white weights can't be negative: saturated colors would turn black.")
        try require(
            abs(film.weights.sum() - 1) <= rowSumTolerance, "black-and-white weights must sum to 1 (they sum to \(film.weights.sum())).")
        try require(film.gamma > 0, "black-and-white gamma must be above 0.")
        try require(film.toeWidth > 0, "black-and-white toe width must be above 0.")
        try require(film.shoulderWidth > 0, "black-and-white shoulder width must be above 0.")
        try require(film.shoulderExposure > film.toeExposure, "the black-and-white shoulder exposure must be above its toe exposure.")
        try requireRisingCurve(
            "black-and-white", toeExposure: film.toeExposure, toeWidth: film.toeWidth, shoulderExposure: film.shoulderExposure,
            shoulderWidth: film.shoulderWidth)
        try require(paper.shape > 0, "black-and-white paper shape must be above 0.")
        try require(paper.isoRange > 0, "black-and-white paper ISO range must be above 0.")
        try require(
            paper.densityRange * isoRangeHighShare > isoRangeLowDensity,
            "black-and-white paper density range is too small to measure an ISO range in.")
    }

    private static func validate(_ paper: FilmStock.Reflection) throws(EmulsionError) {
        let vectors = [paper.gamma, paper.dyeRange, paper.shape, paper.baseReflectance] + paper.dyeDensity.rows
        try require(
            vectors.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite } && paper.surfaceReflectance.isFinite,
            "every paper parameter must be a finite number.")
        try require(paper.gamma.min() > 0, "paper gamma must be above 0.")
        try require(paper.dyeRange.min() > 0, "paper dye range must be above 0.")
        try require(paper.shape.min() > 0, "paper shape must be above 0.")
        try requireDensityConversion(paper.dyeDensity, "paper dye-density")
        try require(
            paper.baseReflectance.min() > 0 && paper.baseReflectance.max() <= 1, "paper base reflectance must be above 0, up to 1.")
        try require((0..<1).contains(paper.surfaceReflectance), "paper surface reflectance must be from 0 to below 1.")
    }

    /// Each layer's dye amount must not fall as exposure rises, over every exposure the engine reaches. The curve's slope
    /// is gamma·[σ(z_t) − σ(z_s)], z_t = (x − toeExposure)/toeWidth and z_s = (x − shoulderExposure)/shoulderWidth, so it
    /// is non-negative exactly where z_t ≥ z_s. z_t − z_s is linear in x: checking both ends of the range covers it all.
    private static func requireRisingNegativeCurves(_ negative: FilmStock.Negative) throws(EmulsionError) {
        for (layer, name) in ["red", "green", "blue"].enumerated() {
            try requireRisingCurve(
                "\(name) layer's", toeExposure: negative.toeExposure[layer], toeWidth: negative.toeWidth[layer],
                shoulderExposure: negative.shoulderExposure[layer], shoulderWidth: negative.shoulderWidth[layer])
        }
    }

    private static func requireRisingCurve(
        _ name: String, toeExposure: Double, toeWidth: Double, shoulderExposure: Double, shoulderWidth: Double
    ) throws(EmulsionError) {
        let rises = [minimumLogExposure, maximumLogExposure].allSatisfy { x in
            (x - toeExposure) / toeWidth >= (x - shoulderExposure) / shoulderWidth
        }
        try require(
            rises,
            "the \(name) negative curve must not fall between log10 exposure "
                + String(format: "%.2f and %+.2f", minimumLogExposure, maximumLogExposure)
                + " from mid-gray, the range the engine reaches: its shoulder bends down before its toe has risen "
                + "(toe width \(toeWidth), shoulder width \(shoulderWidth)).")
    }

    private static func requireDensityConversion(_ matrix: simd_double3x3, _ name: String) throws(EmulsionError) {
        try require((0..<3).allSatisfy { matrix[$0, $0] > 0 }, "the \(name) matrix must have a positive diagonal.")
        try require(matrix.determinant != 0, "the \(name) matrix must be invertible (non-zero determinant).")
    }

    /// Rows summing to 1 is what keeps neutral light neutral through the matrix.
    private static func requireRowsSumToOne(_ m: simd_double3x3, _ name: String) throws(EmulsionError) {
        let sums = m.rows.map { $0.x + $0.y + $0.z }
        try require(
            sums.allSatisfy { abs($0 - 1) <= rowSumTolerance },
            "each \(name) matrix row must sum to 1 so neutrals stay neutral (row sums \(sums)).")
    }

    private func validateCalibration() throws(EmulsionError) {
        let midGray = printLight(SIMD3(repeating: 0.18))
        let timed = (0..<3).allSatisfy { abs(midGray[$0] - middleGrayOut) <= Self.calibrationTolerance }
        try Self.require(
            timed,
            "the printer lights can't time mid-gray to \(middleGrayOut) (mid-gray prints at \(midGray), lights \(printerLights)).")
        // These print a finished photo relative to itself, against the print's own white; plain print film always reaches it.
        if medium == .paper || medium == .slide {
            let white = neutralPrint(0.18 * pow(2, FilmLook.displayCeilingStops))
            try Self.require(
                white > FilmLook.displayShoulderKnee,
                "the \(medium.rawValue) is too flat to print a finished photo's white (it prints at \(white)).")
        }
    }

    private static func require(_ condition: Bool, _ reason: String) throws(EmulsionError) {
        guard condition else { throw .invalidStock(reason) }
    }
}
