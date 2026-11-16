import CoreImage
import Foundation
import Testing

@testable import EmulsionCore

/// Full-resolution renders of named look variants for tuning a look (MOV-148): every DNG in
/// `EMULSION_LOOK_REVIEW_FILES` (colon-separated paths) is developed at full size, at each variant's develop white
/// balance, and written as a Display P3 JPEG (quality 0.95), `<file>.<variant>.jpg`, into `EMULSION_LOOK_REVIEW_DIR`.
/// `EMULSION_LOOK_REVIEW_MAX_DIMENSION` (pixels, long edge) renders a preview instead, as the editor does: a draft
/// develop at that size, made a preview with the clipped light of a full-size develop (`Renderer.preview`). Full size by
/// default.
/// `EMULSION_LOOK_REVIEW_SET=night-glow` renders the Night Glow halo options instead of the Tungsten 800 ones.
/// `EMULSION_LOOK_REVIEW_VARIANTS` (comma-separated name prefixes) renders only the variants it names.
/// Every variant of one file carries that file's grain seed (`ReviewRenders.seed(for:)`), so a file's variants differ
/// only by the look and different files show different grain.
/// Opt-in, so CI and plain `swift test` skip it; nothing it writes belongs in the repo (the files may carry any
/// licence, so their renders stay local).
///
/// Full-size renders can come back with corrupted tiles (MOV-147): each variant is rendered until two renders are
/// byte-identical (at most `maximumRenders`), then tile-checked against an independent render (MOV-147's reference decode);
/// the test fails, loudly, on either.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EMULSION_LOOK_REVIEW_DIR"] != nil), .serialized)
struct LookReviewRenders {
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }
    static let maximumRenders = 4

    static var files: [URL] {
        (environment["EMULSION_LOOK_REVIEW_FILES"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }
    }

    static var maxDimension: CGFloat? {
        environment["EMULSION_LOOK_REVIEW_MAX_DIMENSION"].flatMap(Double.init).map { CGFloat($0) }
    }

    /// A look variant; `halationSpread` overrides the stock's glow width (a review option only, never a stock change).
    struct Variant {
        let name: String
        let adjustments: Adjustments
        var halationSpread: Double?
    }

    /// The variants of the chosen set (`EMULSION_LOOK_REVIEW_SET`), each with grain seed `seed`.
    static func variants(seed: Double) -> [Variant] {
        func seeded(_ a: Adjustments, _ change: (inout Adjustments) -> Void = { _ in }) -> Adjustments {
            var a = a
            a.seed = seed
            change(&a)
            return a
        }
        if environment["EMULSION_LOOK_REVIEW_SET"] == "night-glow" {
            let glow = CuratedLooks.nightGlow
            return [
                Variant(name: "nohalo", adjustments: seeded(glow) { $0.halation = 0 }),
                // For measuring the grain alone (nohalo minus this); not a review option.
                Variant(name: "nohalo-nograin", adjustments: seeded(glow) { ($0.halation, $0.grain) = (0, 0) }),
                Variant(name: "B", adjustments: seeded(glow) { $0.halation = 0.65 }),
                Variant(name: "C", adjustments: seeded(glow) { ($0.halation, $0.highlightEnergyStops) = (0.65, 5.5) }),
                Variant(
                    name: "C2", adjustments: seeded(glow) { ($0.halation, $0.highlightEnergyStops) = (0.5, 4) }, halationSpread: 0.4),
            ]
        }
        return [
            Variant(name: "default-look", adjustments: seeded(Adjustments())),
            Variant(name: "tungsten800", adjustments: seeded(CuratedLooks.tungsten800)),
            Variant(name: "tungsten800-no-halo", adjustments: seeded(CuratedLooks.tungsten800) { $0.halation = 0 }),
            Variant(name: "tungsten800-halation-A-subtle", adjustments: seeded(CuratedLooks.tungsten800) { $0.highlightEnergyStops = 5 }),
            Variant(name: "tungsten800-halation-B-medium", adjustments: seeded(CuratedLooks.tungsten800) { $0.highlightEnergyStops = 6 }),
            Variant(
                name: "tungsten800-halation-C-stronger", adjustments: seeded(CuratedLooks.tungsten800) { $0.highlightEnergyStops = 7 }),
            Variant(name: "tungsten800-no-leak", adjustments: seeded(CuratedLooks.tungsten800)),
        ]
            + lightLeakSeeds.flatMap { cause in
                (cause.strongToo ? [0.6, 1.0] : [0.6]).flatMap { amount in
                    cause.seeds.map { leak in
                        Variant(
                            name: "tungsten800-leak-\(amount)-\(cause.slug)-s\(leak)",
                            adjustments: seeded(CuratedLooks.tungsten800) { ($0.lightLeak, $0.lightLeakVariation) = (amount, leak) })
                    }
                }
            }
    }

    /// Light leak variants (MOV-150): the first twelve variations of each cause on a 4:3 frame, at amount 0.6, and the
    /// bands and fog at 1 too; wound roll draws with no other cause (and 16, which has two); back not closed four from
    /// each long edge and four from both; twelve mixes of causes; the twelve three-cause draws with the most orange area.
    static let lightLeakSeeds: [(slug: String, strongToo: Bool, seeds: [Int])] = [
        ("gate-seal", false, [3, 5, 8, 10, 13, 15, 22, 24, 25, 26, 30, 31]),
        ("back-not-closed", false, [19, 127, 158, 199, 80, 88, 126, 155, 39, 73, 108, 173]),
        ("wound-roll", true, [12, 18, 33, 38, 46, 50, 52, 75, 87, 91, 101, 16]),
        ("loading-band", true, [1, 48, 63, 74, 95, 96, 103, 106, 109, 144, 146, 151]),
        ("loading-fog", true, [6, 69, 139, 723, 1199, 1263, 156, 216, 320, 445, 538, 1009]),
        ("base-piping", false, [2, 4, 7, 9, 14, 17, 20, 21, 29, 32, 34, 35]),
        ("front-pinhole", false, [0, 11, 40, 58, 77, 79, 92, 104, 113, 117, 119, 120]),
        ("mixed", false, [357, 346, 2496, 1009, 6, 25, 29, 11, 16, 23, 589, 136]),
        ("three-cause", false, [1202, 796, 4689, 4514, 3946, 521, 205, 4680, 1553, 3921, 1798, 1247]),
    ]

    /// The variants `EMULSION_LOOK_REVIEW_VARIANTS` (comma-separated name prefixes) names; all when unset.
    static func selected(_ variants: [Variant]) -> [Variant] {
        guard let names = environment["EMULSION_LOOK_REVIEW_VARIANTS"]?.split(separator: ",") else { return variants }
        return variants.filter { variant in names.contains { variant.name.hasPrefix($0) } }
    }

    /// `renderer.render`, or for a variant with a spread override the film render with the glow blurred at that spread.
    static func render(_ renderer: Renderer, _ negative: Negative, _ variant: Variant) throws -> CIImage {
        guard let spread = variant.halationSpread else { return try renderer.render(negative, variant.adjustments) }
        return try renderFilm(renderer, negative, variant.adjustments, glowModel: spreadModel(variant.adjustments.stock, spread))
    }

    /// The stock's model with its halation spread replaced.
    static func spreadModel(_ stock: FilmStockChoice, _ spread: Double) throws -> FilmModel {
        var file = try FilmStock.bundled(named: stock == .tungsten ? "tungsten-500" : "emulsion-default")
        file.rendering.halationSpread = spread
        return try FilmModel(stock: file)
    }

    /// `Renderer.renderFilm` with the glow made by `glowModel`; `rendersLikeTheRenderer` keeps the two in step.
    static func renderFilm(_ renderer: Renderer, _ negative: Negative, _ edit: Adjustments, glowModel: FilmModel) throws -> CIImage {
        let a = edit.clamped()
        let kernels = renderer.kernels
        let extent = negative.image.extent
        let scene = try renderer.exposedScene(negative, a)
        var estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)?
        if a.usesClippedHighlightEstimate, let clipLevel = negative.clipLevel,
            let energy = Halation.highlightEnergy(stops: a.highlightEnergyStops, clipLevel: clipLevel)
        {
            estimate = (energy, try negative.clippedHighlights ?? kernels.clippedHighlights(of: negative.image, clipLevel: clipLevel))
        }
        let glow =
            a.halation > 0 ? try kernels.halationGlow(of: scene, model: glowModel, saturation: a.printSaturation, estimate: estimate) : nil
        var image = try renderer.filmPrint(negative, exposed: scene, glow: glow, a)
        if a.scanToning > 0 { image = try kernels.scanToned(image, amount: a.scanToning) }
        if a.highlights != 0 || a.shadows != 0 { image = try kernels.applyLocalTone(image, shadows: a.shadows, highlights: a.highlights) }
        if a.grain > 0 { image = try kernels.printGrain(image, amount: a.grain, seed: a.seed) }
        return image.cropped(to: extent)
    }

    @Test func writesVariants() throws {
        let output = try #require(Self.environment["EMULSION_LOOK_REVIEW_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) })
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try #require(!Self.files.isEmpty, "set EMULSION_LOOK_REVIEW_FILES to colon-separated DNG paths")
        let renderer = try Renderer()
        for url in Self.files {
            let data = try Data(contentsOf: url)
            let name = url.deletingPathExtension().lastPathComponent
            for variant in Self.selected(Self.variants(seed: ReviewRenders.seed(for: url.lastPathComponent))) {
                let balance = variant.adjustments.developWhiteBalance
                var renders: [Data] = []
                var agreed: Data?
                var negative: Negative?
                while agreed == nil && renders.count < Self.maximumRenders {
                    var developed = try renderer.developer.develop(data, maxDimension: Self.maxDimension, whiteBalance: balance)
                    if let maxDimension = Self.maxDimension {
                        let full = try renderer.developer.develop(data, whiteBalance: balance)
                        developed = try renderer.preview(
                            developed, longestEdge: maxDimension, clippedLight: renderer.measureClippedLight(of: full))
                    }
                    let jpeg = try renderer.export(Self.render(renderer, developed, variant), format: .jpeg, quality: 0.95)
                    agreed = renders.first { $0 == jpeg }
                    renders.append(jpeg)
                    negative = developed
                }
                let file = output.appending(path: "\(name).\(variant.name).jpg")
                let developed = try #require(negative)
                guard let agreed else {
                    Issue.record("\(file.lastPathComponent): no two of \(renders.count) renders were byte-identical (MOV-147)")
                    continue
                }
                // Checked against an independent render: the contrast-0 decode rendered alone (MOV-147's reference), a draft
                // made a preview the same way when one is asked for. A repeat can't catch a corruption that repeats.
                var independent = try FullSizeRenderTests.referenceNegative(
                    data, anchor: developed.exposureAnchorStops, whiteBalance: balance)
                if let maxDimension = Self.maxDimension {
                    let draft = try FullSizeRenderTests.referenceNegative(
                        data, anchor: developed.exposureAnchorStops, whiteBalance: balance, maxDimension: maxDimension)
                    independent = try renderer.preview(
                        draft, longestEdge: maxDimension, clippedLight: renderer.measureClippedLight(of: independent))
                }
                let reference = try renderer.export(Self.render(renderer, independent, variant), format: .jpeg, quality: 0.95)
                let worst = try #require(
                    TileComparison.decoded(agreed).flatMap { image in
                        TileComparison.decoded(reference).flatMap { TileComparison.worstTile(image, against: $0) }
                    })
                guard worst.codes < TileComparison.corruptionThreshold else {
                    let codes = String(format: "%.1f", worst.codes)
                    Issue.record(
                        "\(file.lastPathComponent): tile at x \(worst.x), y \(worst.y) differs from the independent render by \(codes) codes (MOV-147)"
                    )
                    try agreed.write(to: output.appending(path: "\(name).\(variant.name).CORRUPT.jpg"))
                    continue
                }
                try agreed.write(to: file)
                print(
                    "\(file.lastPathComponent): " + Self.report(developed, balance: balance, renders: renders.count)
                        + String(format: ", worst tile against the independent render %.2f codes", worst.codes))
            }
        }
    }

    private static func report(_ negative: Negative, balance: CameraWhiteBalance?, renders: Int) -> String {
        let asShot = negative.asShotWhiteBalance.map { "as shot \(Int($0.temperature)) K" } ?? "as shot"
        let developedAt = balance.map { "\(Int($0.temperature)) K" } ?? asShot
        let size = "\(Int(negative.size.width))×\(Int(negative.size.height))"
        let levels = String(
            format: "exposure anchor %+.3f stops, clip level %.3f", negative.exposureAnchorStops, negative.clipLevel ?? .nan)
        return "\(size), \(renders) renders until two agreed, white balance \(developedAt), \(levels)"
    }
}
