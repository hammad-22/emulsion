import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// One golden: a scene rendered with fixed adjustments (and a fixed grain seed). `name` is
/// `scene.variant`, also the golden's file name.
struct RegressionCase: Sendable {
    let name: String
    let scene: @Sendable () throws -> CIImage
    let adjustments: Adjustments
    /// `.displayReferred` cases give a finished picture; it is re-rendered from a scene estimate.
    var contract: InputContract = .sceneReferred
    var thresholds = VisualRegression.thresholds
    /// The input's clip level (`Negative.clipLevel`), for the clipped-highlight estimate; nil: none.
    var clipLevel: Double? = nil
}

extension RegressionCase {
    static let all: [RegressionCase] = pointCases + spatialCases + nightCases + displayCases + realSceneCases + digicamCases

    static func named(_ name: String) throws -> RegressionCase {
        try #require(all.first { $0.name == name }, "no regression case named \(name)")
    }

    static func adjust(_ base: Adjustments = .neutral, _ change: (inout Adjustments) -> Void) -> Adjustments {
        var a = base
        change(&a)
        return a
    }

    /// Point (per-pixel) variants: no grain, no halation.
    private static let pointVariants: [(name: String, adjustments: Adjustments)] = [
        ("neutral", .neutral),
        ("exposure-plus2", adjust { $0.exposure = 2 }),
        ("exposure-minus2", adjust { $0.exposure = -2 }),
        ("warm", adjust { ($0.warmth, $0.tint) = (0.6, -0.3) }),
        ("cool", adjust { ($0.warmth, $0.tint) = (-0.6, 0.3) }),
        ("color-plus", adjust { $0.color = 0.7 }),
        ("color-minus", adjust { $0.color = -0.7 }),
    ]

    private static let pointScenes: [(name: String, image: @Sendable () -> CIImage)] = [
        ("wedge", { SceneFixtures.wedge().image }),
        ("chart24", SceneFixtures.chart24),
        ("primaries", { SceneFixtures.primaries() }),
        ("skin-like", SceneFixtures.skinLike),
    ]

    private static let pointCases = pointScenes.flatMap { scene in
        pointVariants.map { RegressionCase(name: "\(scene.name).\($0.name)", scene: scene.image, adjustments: $0.adjustments) }
    }

    /// The suite's default look: `Adjustments()` (grain 1 at size 1.75 and color 0.3, halation 0.35) with a fixed seed.
    static let defaultLook = adjust(Adjustments()) { $0.seed = 7 }

    private static let spatialCases: [RegressionCase] = {
        let highlight: @Sendable () -> CIImage = { SceneFixtures.highlightPoint(size: 200) }
        let gradient: @Sendable () -> CIImage = { SceneFixtures.gradientScene() }
        return [
            RegressionCase(name: "highlight-point.halation", scene: highlight, adjustments: adjust { $0.halation = 1 }),
            RegressionCase(
                name: "highlight-point.halation-unbacked", scene: highlight,
                adjustments: adjust { ($0.halation, $0.backing) = (1, .unbacked) }),
            RegressionCase(
                name: "highlight-point.halation-exposed", scene: highlight, adjustments: adjust { ($0.exposure, $0.halation) = (1.5, 0.35) }
            ),
            RegressionCase(
                name: "gradient.localtone-recover", scene: gradient, adjustments: adjust { ($0.highlights, $0.shadows) = (0.8, 0.8) }),
            RegressionCase(
                name: "gradient.localtone-contrast", scene: gradient, adjustments: adjust { ($0.highlights, $0.shadows) = (-0.8, -0.8) }),
            RegressionCase(name: "gradient.default-look", scene: gradient, adjustments: defaultLook),
            RegressionCase(name: "gradient.grain", scene: gradient, adjustments: adjust { ($0.grain, $0.seed) = (1, 3) }),
            RegressionCase(name: "gradient.light-leak", scene: gradient, adjustments: tungsten800Bands),
            RegressionCase(name: "chart24.color-mixer", scene: SceneFixtures.chart24, adjustments: mixed),
            RegressionCase(name: "chart24.paper", scene: SceneFixtures.chart24, adjustments: adjust { $0.printMaterial = .paper }),
        ]
    }()

    /// A color mixer edit (MOV-67) that moves every slider of a few bands.
    private static let mixed = adjust {
        $0.colorMixer[.red] = .init(hue: 0.5, saturation: 0.4, luminance: -0.3)
        $0.colorMixer[.green] = .init(hue: 0.8, saturation: -0.5, luminance: -0.4)
        $0.colorMixer[.blue] = .init(hue: -0.6, saturation: 0.7, luminance: -0.8)
    }

    /// The curated "Tungsten 800" look (MOV-148) with a fixed seed.
    static let tungsten800 = adjust(CuratedLooks.tungsten800) { $0.seed = 7 }
    /// Tungsten 800 with a light leak (MOV-150): on a 4:3 frame variation 74 is a loading band, 156 a deep loading fog.
    static let tungsten800Bands = adjust(tungsten800) { ($0.lightLeak, $0.lightLeakVariation) = (0.6, 74) }
    static let tungsten800Fog = adjust(tungsten800) { ($0.lightLeak, $0.lightLeakVariation) = (0.6, 156) }

    /// A lamp clipped as a night RAW file clips it: a point at the clip level (2.0, about the brightest pixels of the
    /// iPhone night DNGs the look was tuned on) on a dark background.
    private static let nightPointClip = 2.0
    private static let nightCases: [RegressionCase] = {
        let lamp: @Sendable () -> CIImage = { SceneFixtures.highlightPoint(size: 200, level: Float(nightPointClip)) }
        return [
            RegressionCase(name: "night-point.tungsten800", scene: lamp, adjustments: tungsten800, clipLevel: nightPointClip),
            RegressionCase(
                name: "night-point.highlight-energy", scene: lamp,
                adjustments: adjust { ($0.halation, $0.backing, $0.highlightEnergyStops) = (1, .unbacked, 6) }, clipLevel: nightPointClip),
        ]
    }()

    /// A finished Display P3 picture (gray ramp, near-white sky, saturated patches) through the
    /// display-referred path.
    private static let displayCases: [RegressionCase] = [
        ("neutral", Adjustments.neutral), ("exposure-plus2", adjust { $0.exposure = 2 }), ("exposure-minus2", adjust { $0.exposure = -2 }),
    ].map {
        RegressionCase(
            name: "display-chart.\($0.0)", scene: { DisplayFixtures.proofChart() }, adjustments: $0.1, contract: .displayReferred)
    }

    private static let graded = adjust {
        ($0.exposure, $0.warmth, $0.color) = (0.7, 0.3, 0.4)
        ($0.grain, $0.halation, $0.seed) = (0.6, 0.6, 11)
    }

    private static let realSceneCases: [RegressionCase] = RealScene.allCases.flatMap { scene in
        let photo = VisualRegression.photoThresholds
        return [
            RegressionCase(
                name: "\(scene.rawValue).default-look", scene: { try scene.image() }, adjustments: defaultLook, thresholds: photo),
            RegressionCase(name: "\(scene.rawValue).graded", scene: { try scene.image() }, adjustments: graded, thresholds: photo),
            RegressionCase(
                name: "\(scene.rawValue).localtone", scene: { try scene.image() },
                adjustments: adjust { ($0.highlights, $0.shadows) = (0.5, 0.4) }, thresholds: VisualRegression.photoLocalToneThresholds),
        ] + (scene == .iphone12ProRAW ? [tungsten800Photo(scene), tungsten800Photo(scene, leak: true), paperPhoto(scene)] : [])
    }

    /// The default look printed on photo paper (MOV-213).
    private static func paperPhoto(_ scene: RealScene) -> RegressionCase {
        RegressionCase(
            name: "\(scene.rawValue).paper", scene: { try scene.image() }, adjustments: adjust(defaultLook) { $0.printMaterial = .paper },
            thresholds: VisualRegression.photoThresholds)
    }

    /// The frozen iPhone photo is scene light developed as shot, so the stock's film balance (a RAW develop setting)
    /// doesn't reach it; the rest of the look does. Clip level 2^(BaselineExposure + anchor) = 2^(−0.30 + 1.01): the
    /// CC0 original's BaselineExposure read through CIRAWFilter, and its anchor in `Scenes/PROVENANCE.md`.
    private static func tungsten800Photo(_ scene: RealScene, leak: Bool = false) -> RegressionCase {
        RegressionCase(
            name: "\(scene.rawValue).tungsten800\(leak ? "-light-leak" : "")", scene: { try scene.image() },
            adjustments: leak ? tungsten800Fog : tungsten800,
            thresholds: VisualRegression.photoThresholds, clipLevel: pow(2, -0.30 + 1.01))
    }

    /// The digicam process (MOV-149) at its default amounts.
    static let digicamLook = adjust {
        ($0.process, $0.grain, $0.halation, $0.seed) = (.digicam, DigicamLook.defaultNoise, DigicamLook.defaultProcessing, 7)
    }

    /// The 24 patches as a 6 × 4 grid of 16 × 18 px cells: 96 × 72, already 4:3, so the digicam
    /// crop keeps every patch.
    static func chart24Grid() -> CIImage {
        let patches = SceneFixtures.chart24Patches.map(\.linear)
        return Fixtures.image(width: 96, height: 72, space: SceneFixtures.linear) { x, y in patches[(3 - y / 18) * 6 + x / 16] }
    }

    private static let digicamCases: [RegressionCase] = [
        RegressionCase(name: "chart24-grid.digicam", scene: { chart24Grid() }, adjustments: digicamLook),
        RegressionCase(
            name: "\(RealScene.iphone12ProRAW.rawValue).digicam", scene: { try RealScene.iphone12ProRAW.image() }, adjustments: digicamLook,
            thresholds: VisualRegression.photoThresholds),
    ]
}
