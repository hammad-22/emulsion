import Foundation

/// The complete, deliberately small edit model, persisted per photo in the library index.
///
/// The controls are shared by both processes. In the digicam process exposure is set before the
/// sensor clip, Warmth and Tint shift the camera's white balance (channel gains, not printer
/// lights), Color is saturation, Grain is sensor noise and Halation is the in-camera processing
/// (purple fringing, corner softness, vignette, sharpening halos and, in exports, JPEG
/// compression; 0 is clean).
public struct Adjustments: Codable, Hashable, Sendable {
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
    /// Texture (0 … 1): grain (the printed grain, `Kernels.printGrain`) and halation.
    public var grain: Double = FilmLook.grainAmount
    public var halation: Double = 0.35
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
    /// What that negative is printed on; the digicam process ignores it.
    public var printMaterial: PrintMaterial = .film
    /// Exposure index relative to the stock's box speed, in stops (−2…2); see docs/ENGINE.md, "Night film".
    public var ratingStops: Double = 0
    /// Clipped-highlight estimate for the halation glow, in stops (0…10; 0 off); artistic.
    public var highlightEnergyStops: Double = 0
    /// Scan toning amount (0…1; 0 off); artistic (`ScanToning`).
    public var scanToning: Double = 0
    /// Light leak amount (0…1; 0 off) and which leak (`lightLeakVariationRange`); artistic (`LightLeak`).
    public var lightLeak: Double = 0
    public var lightLeakVariation = 0
    /// Hue, saturation and luminance per color band of the scene; both processes, artistic.
    public var colorMixer = ColorMixer()
    /// Crop, straighten, turn and flip: the photo's own, like its seed.
    public var framing = Framing()

    public init() {}

    /// Seeds are whole numbers below 2^23: exact in the kernels' floats, and the seeded hash (SeededHash.h) keeps
    /// neighbours apart there.
    public static let grainSeedCount = 1 << 23

    /// The grain seed for a name (a file's or a bundled sample's): FNV-1a 32-bit of its UTF-8, mod `grainSeedCount`.
    static func grainSeed(forName name: String) -> Double {
        let hash = name.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        return Double(Int(hash) % grainSeedCount)
    }

    /// The ranges `clamped()` enforces, which the editor's controls share.
    public static let exposureRange = -3.0...3.0
    public static let balanceRange = -1.0...1.0
    public static let amountRange = 0.0...1.0
    static let ratingRange = -2.0...2.0
    public static let highlightEnergyRange = 0.0...10.0
    /// The light leak's variations: whole numbers the kernel holds exactly.
    public static let lightLeakVariationRange = 0...(LightLeak.variationCount - 1)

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
        a.grain = grain.clamped(to: Self.amountRange)
        a.halation = halation.clamped(to: Self.amountRange)
        a.whiteBalance = whiteBalance?.clamped()
        a.ratingStops = ratingStops.clamped(to: Self.ratingRange)
        a.highlightEnergyStops = highlightEnergyStops.clamped(to: Self.highlightEnergyRange)
        a.scanToning = scanToning.clamped(to: Self.amountRange)
        a.lightLeak = lightLeak.clamped(to: Self.amountRange)
        a.lightLeakVariation = lightLeakVariation.clamped(to: Self.lightLeakVariationRange)
        a.colorMixer = colorMixer.clamped()
        a.framing = framing.clamped()
        return a
    }

    /// Whether the edit uses the clipped-highlight estimate (film process only; needs a clip level too). Clamping can't
    /// change these tests: both ranges start at 0.
    public var usesClippedHighlightEstimate: Bool {
        process == .film && halation > 0 && highlightEnergyStops > 0
    }

    /// A different light leak variation, picked at random (the editor's Shuffle).
    mutating func shuffleLightLeak<Generator: RandomNumberGenerator>(using generator: inout Generator) {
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
    /// These settings on the photo `current` edits: what belongs to the photo and never to a look (grain seed, white
    /// balance, framing) stays as `current` has it.
    public func keepingPhotoSettings(of current: Adjustments) -> Adjustments {
        var result = self
        (result.seed, result.whiteBalance, result.framing) = (current.seed, current.whiteBalance, current.framing)
        return result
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
        try decode(.seed, into: &seed)
        try decode(.whiteBalance, into: &whiteBalance)
        try decode(.ratingStops, into: &ratingStops)
        try decode(.highlightEnergyStops, into: &highlightEnergyStops)
        try decode(.scanToning, into: &scanToning)
        try decode(.lightLeak, into: &lightLeak)
        try decode(.lightLeakVariation, into: &lightLeakVariation)
        try decode(.colorMixer, into: &colorMixer)
        // A backing, stock, print material, process or framing a later version added is unknown here: keep the default
        // (rem-jet, the standard stock, print film, film, the whole photo) rather than fail to read the whole library
        // (MOV-128); the edit's other settings still apply.
        func decodeIfKnown<Value: Decodable>(_ key: CodingKeys, into value: inout Value) {
            value = (try? saved.decodeIfPresent(Value.self, forKey: key)) ?? value
        }
        decodeIfKnown(.backing, into: &backing)
        decodeIfKnown(.stock, into: &stock)
        decodeIfKnown(.printMaterial, into: &printMaterial)
        decodeIfKnown(.process, into: &process)
        decodeIfKnown(.framing, into: &framing)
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
    var model: FilmModel { stock.model(on: printMaterial) }

    /// The white balance a RAW photo is developed at: the user's, else the stock's colour balance (a tungsten stock
    /// develops at 3200 K, so tungsten light renders near neutral and daylight blue), else nil (as shot). Approximated:
    /// a von Kries-style adaptation in the RAW decoder's camera space, not the film's spectral response. Photos that
    /// aren't RAW keep the balance baked into them.
    public var developWhiteBalance: CameraWhiteBalance? { whiteBalance ?? filmWhiteBalance }

    /// The stock's colour balance as a RAW white balance (tint 0), or nil when the stock has none, or the process isn't
    /// film (the digicam process has no stock), and RAW develops as shot: where the editor's white balance rests while
    /// the user has set none.
    public var filmWhiteBalance: CameraWhiteBalance? {
        guard process == .film else { return nil }
        return model.colorBalanceKelvin.map { CameraWhiteBalance(temperature: $0, tint: 0) }
    }
}
