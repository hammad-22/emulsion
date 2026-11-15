import Foundation

/// The complete, deliberately small edit model, persisted per photo in the library index.
///
/// The controls are shared by both processes. In the digicam process exposure is set before the
/// sensor clip, Warmth and Tint shift the camera's white balance (channel gains, not printer
/// lights), Color is saturation, Grain is sensor noise and Halation is the in-camera processing
/// (purple fringing, corner softness, vignette, sharpening halos and, in exports, JPEG
/// compression; 0 is clean).
public struct Adjustments: Codable, Equatable, Sendable {
    /// Scene exposure in stops (−3…3).
    public var exposure: Double = 0
    /// Printer-light warmth (−1 cool … 1 warm) and tint (−1 green … 1 magenta).
    public var warmth: Double = 0
    public var tint: Double = 0
    /// Color density (−1 … 1; 0 is the look).
    public var color: Double = 0
    /// Local tone (−1 … 1). Positive highlights recover, positive shadows lift.
    public var highlights: Double = 0
    public var shadows: Double = 0
    /// Grain amount (see `grainRange(for:)`; 1 is the datasheet granularity) and halation (0 … 1).
    public var grain: Double = FilmLook.grainAmount
    public var halation: Double = 0.35
    /// Grain clump size (1…3, a frame that many times narrower) and its color part (0 mono … 1 measured).
    public var grainSize: Double = FilmLook.grainSize
    public var grainColor: Double = FilmLook.grainColor
    /// What stops halation at the back of the negative.
    public var backing: AntihalationBacking = .remJet
    public var process: RenderProcess = .film
    /// Grain pattern seed, fixed per photo so re-renders and exports match.
    public var seed: Double = 0
    /// RAW white balance, applied when the photo is developed (nil: as shot); the printer lights
    /// above act at print.
    public var whiteBalance: CameraWhiteBalance?
    /// The negative the photo is printed with.
    public var stock: FilmStockChoice = .standard
    /// Exposure index relative to the stock's box speed, in stops (−2…2); see docs/ENGINE.md, "Night film".
    public var ratingStops: Double = 0
    /// Clipped-highlight estimate for the halation glow, in stops (0…10; 0 off); artistic.
    public var highlightEnergyStops: Double = 0
    /// Scan toning amount (0…1; 0 off); artistic (`ScanToning`).
    public var scanToning: Double = 0
    /// Light leak amount (0…1; 0 off) and which leak (`lightLeakVariationRange`); artistic (`LightLeak`).
    public var lightLeak: Double = 0
    public var lightLeakVariation = 0

    public init() {}

    /// The ranges `clamped()` enforces, which the editor's controls share.
    public static let exposureRange = -3.0...3.0
    public static let balanceRange = -1.0...1.0
    public static let amountRange = 0.0...1.0
    static let ratingRange = -2.0...2.0
    static let highlightEnergyRange = 0.0...10.0
    /// Grain clump size: 1 is the measured grain, 3 a frame that many times narrower.
    public static let grainSizeRange = 1.0...3.0
    /// The light leak's variations: whole numbers the kernel holds exactly.
    public static let lightLeakVariationRange = 0...(LightLeak.variationCount - 1)

    /// The Grain control's range: film grain to `FilmLook.maximumGrainAmount`, the digicam process's noise to 1.
    public static func grainRange(for process: RenderProcess) -> ClosedRange<Double> {
        switch process {
        case .film: 0...FilmLook.maximumGrainAmount
        case .digicam: 0...DigicamLook.maximumNoise
        }
    }

    /// The default edit in `process`, where Reset returns a control: the digicam process has its own Noise and Processing.
    public static func defaults(for process: RenderProcess) -> Adjustments {
        var a = Adjustments()
        a.process = process
        if process == .digicam { (a.grain, a.halation) = (DigicamLook.defaultNoise, DigicamLook.defaultProcessing) }
        return a
    }
    public static let neutral: Adjustments = {
        var a = Adjustments()
        a.grain = 0
        a.halation = 0
        return a
    }()

    public func clamped() -> Adjustments {
        var a = self
        a.exposure = exposure.clamped(to: Self.exposureRange)
        for k in [\Adjustments.warmth, \.tint, \.color, \.highlights, \.shadows] {
            a[keyPath: k] = a[keyPath: k].clamped(to: Self.balanceRange)
        }
        a.grain = grain.clamped(to: Self.grainRange(for: process))
        a.halation = halation.clamped(to: Self.amountRange)
        a.grainSize = grainSize.clamped(to: Self.grainSizeRange)
        a.grainColor = grainColor.clamped(to: Self.amountRange)
        a.whiteBalance = whiteBalance?.clamped()
        a.ratingStops = ratingStops.clamped(to: Self.ratingRange)
        a.highlightEnergyStops = highlightEnergyStops.clamped(to: Self.highlightEnergyRange)
        a.scanToning = scanToning.clamped(to: Self.amountRange)
        a.lightLeak = lightLeak.clamped(to: Self.amountRange)
        a.lightLeakVariation = min(
            max(lightLeakVariation, Self.lightLeakVariationRange.lowerBound), Self.lightLeakVariationRange.upperBound)
        return a
    }

    /// Whether the clamped edit uses the clipped-highlight estimate (film process only; needs a clip level too).
    public var usesClippedHighlightEstimate: Bool {
        let a = clamped()
        return a.process == .film && a.halation > 0 && a.highlightEnergyStops > 0
    }

    /// A different light leak variation, picked at random (the editor's Shuffle).
    public mutating func shuffleLightLeak<Generator: RandomNumberGenerator>(using generator: inout Generator) {
        var next = lightLeakVariation
        while next == lightLeakVariation { next = Int.random(in: Self.lightLeakVariationRange, using: &generator) }
        lightLeakVariation = next
    }

    public mutating func shuffleLightLeak() {
        var generator = SystemRandomNumberGenerator()
        shuffleLightLeak(using: &generator)
    }
}

extension Adjustments {
    /// Reads edits saved by any version. A field missing from the file keeps its default,
    /// so adding a field never makes an existing library unreadable (MOV-128). Every
    /// stored property needs a line here; `AdjustmentsCodingTests` checks the count.
    public init(from decoder: any Decoder) throws {
        self.init()
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func decode<Value: Decodable>(_ key: CodingKeys, into value: inout Value) throws {
            value = try saved.decodeIfPresent(Value.self, forKey: key) ?? value
        }
        try decode(.exposure, into: &exposure)
        try decode(.warmth, into: &warmth)
        try decode(.tint, into: &tint)
        try decode(.color, into: &color)
        try decode(.highlights, into: &highlights)
        try decode(.shadows, into: &shadows)
        try decode(.grain, into: &grain)
        try decode(.halation, into: &halation)
        try decode(.grainSize, into: &grainSize)
        try decode(.grainColor, into: &grainColor)
        try decode(.backing, into: &backing)
        try decode(.seed, into: &seed)
        try decode(.whiteBalance, into: &whiteBalance)
        // A stock a later version added is unknown here: print with the standard stock rather than fail to read the
        // whole library (the edit's other settings still apply).
        stock = (try? saved.decodeIfPresent(FilmStockChoice.self, forKey: .stock)) ?? stock
        try decode(.ratingStops, into: &ratingStops)
        try decode(.highlightEnergyStops, into: &highlightEnergyStops)
        try decode(.scanToning, into: &scanToning)
        try decode(.lightLeak, into: &lightLeak)
        try decode(.lightLeakVariation, into: &lightLeakVariation)
        // A process this version doesn't know (saved by a newer app) renders as film rather than
        // making the whole library index unreadable.
        process = (try? saved.decodeIfPresent(RenderProcess.self, forKey: .process)) ?? .film
    }
}

extension Adjustments {
    /// User printer lights (log10 print exposure), added to the calibrated ones. Lab convention:
    /// more light in a channel prints more of its complementary dye, so Warmth adds blue light
    /// and removes red; Tint adds green.
    var printerLights: SIMD3<Double> { SIMD3(-warmth, tint, warmth) * FilmLook.printerPoint }
    /// Saturation the film system applies to the scene, from the Color control.
    var printSaturation: Double { 1 + color * (color >= 0 ? FilmLook.colorBoost : FilmLook.colorCut) }

    /// The film system this edit prints with.
    var model: FilmModel { stock.model }

    /// The white balance a RAW photo is developed at: the user's, else the stock's colour balance (a tungsten stock
    /// develops at 3200 K, so tungsten light renders near neutral and daylight blue), else nil (as shot). Approximated:
    /// a von Kries-style adaptation in the RAW decoder's camera space, not the film's spectral response. Photos that
    /// aren't RAW keep the balance baked into them.
    public var developWhiteBalance: CameraWhiteBalance? { whiteBalance ?? filmWhiteBalance }

    /// The stock's colour balance as a RAW white balance (tint 0), or nil when the stock has none and RAW develops as
    /// shot: where the editor's white balance rests while the user has set none.
    public var filmWhiteBalance: CameraWhiteBalance? {
        model.colorBalanceKelvin.map { CameraWhiteBalance(temperature: $0, tint: 0) }
    }
}

extension Double {
    fileprivate func clamped(to range: ClosedRange<Double>) -> Double { min(range.upperBound, max(range.lowerBound, self)) }
}
