import Foundation
import Testing

@testable import EmulsionCore

/// Full-resolution renders of named look variants for tuning a look (MOV-148): every DNG in
/// `EMULSION_LOOK_REVIEW_FILES` (colon-separated paths) is developed at full size, at each variant's develop white
/// balance, and written as a Display P3 JPEG (quality 0.95), `<file>.<variant>.jpg`, into `EMULSION_LOOK_REVIEW_DIR`.
/// `EMULSION_LOOK_REVIEW_MAX_DIMENSION` (pixels, long edge) renders a preview instead, as the editor does: a draft
/// develop at that size, made a preview with the clipped light of a full-size develop (`Renderer.preview`). Full size by
/// default. `EMULSION_LOOK_REVIEW_VARIANTS` (comma-separated name prefixes) renders only the variants it names, and
/// `EMULSION_LOOK_REVIEW_BUFFERED=1` renders every variant from a develop rendered into a buffer first (`materialize`),
/// never from the lazy RAW decode.
/// Opt-in, so CI and plain `swift test` skip it; nothing it writes belongs in the repo (the files may carry any
/// licence, so their renders stay local).
///
/// Full-size renders can come back with corrupted tiles (MOV-147): each variant is rendered until two renders are
/// byte-identical (at most `maximumRenders`), then tile-checked against an independent render from a buffered develop;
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

    static var isBuffered: Bool { environment["EMULSION_LOOK_REVIEW_BUFFERED"] == "1" }

    /// The variants `EMULSION_LOOK_REVIEW_VARIANTS` names (all when unset).
    static var selectedVariants: [(name: String, adjustments: Adjustments)] {
        guard let names = environment["EMULSION_LOOK_REVIEW_VARIANTS"]?.split(separator: ",") else { return variants }
        return variants.filter { variant in names.contains { variant.name.hasPrefix($0) } }
    }

    /// Light leak variants (MOV-150): seeds 1–3 are edge glows, 4 fog from one end, 9 bands across the film.
    static let lightLeakAmounts = [0.3, 0.6, 1.0]
    static let lightLeakSeeds = [1, 2, 3]
    static let lightLeakShapeSeeds = [4, 9]

    /// Grain seeds are whole numbers below this, as the app's photos get (exact in the grain kernel's floats).
    static let grainSeedCount: UInt32 = 1024

    /// A grain seed per file (FNV-1a of its name), so each photo gets its own grain, as in the app, and every variant
    /// of one file the same grain.
    static func grainSeed(forFileNamed name: String) -> Double {
        let hash = name.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        return Double(hash % grainSeedCount)
    }

    /// The variants; each file renders them with its own grain seed (`grainSeed(forFileNamed:)`).
    static var variants: [(name: String, adjustments: Adjustments)] {
        func edited(_ a: Adjustments, _ change: (inout Adjustments) -> Void = { _ in }) -> Adjustments {
            var a = a
            change(&a)
            return a
        }
        return [
            ("default-look", edited(Adjustments())),
            ("tungsten800", edited(CuratedLooks.tungsten800)),
            ("tungsten800-no-halo", edited(CuratedLooks.tungsten800) { $0.halation = 0 }),
            ("tungsten800-halation-A-subtle", edited(CuratedLooks.tungsten800) { $0.highlightEnergyStops = 5 }),
            ("tungsten800-halation-B-medium", edited(CuratedLooks.tungsten800) { $0.highlightEnergyStops = 6 }),
            ("tungsten800-halation-C-stronger", edited(CuratedLooks.tungsten800) { $0.highlightEnergyStops = 7 }),
            ("tungsten800-no-leak", edited(CuratedLooks.tungsten800)),
        ]
            + lightLeakAmounts.flatMap { amount in
                lightLeakSeeds.map { leak in
                    (
                        "tungsten800-leak-\(amount)-s\(leak)",
                        edited(CuratedLooks.tungsten800) { ($0.lightLeak, $0.lightLeakVariation) = (amount, leak) }
                    )
                }
            }
            + [0.6, 1.0].flatMap { amount in
                lightLeakShapeSeeds.map { leak in
                    (
                        "tungsten800-leak-\(amount)-s\(leak)",
                        edited(CuratedLooks.tungsten800) { ($0.lightLeak, $0.lightLeakVariation) = (amount, leak) }
                    )
                }
            }
    }

    @Test func writesVariants() throws {
        let output = try #require(Self.environment["EMULSION_LOOK_REVIEW_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) })
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try #require(!Self.files.isEmpty, "set EMULSION_LOOK_REVIEW_FILES to colon-separated DNG paths")
        let renderer = try Renderer()
        for url in Self.files {
            let data = try Data(contentsOf: url)
            let name = url.deletingPathExtension().lastPathComponent
            let grainSeed = Self.grainSeed(forFileNamed: url.lastPathComponent)
            for var variant in Self.selectedVariants {
                variant.adjustments.seed = grainSeed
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
                    let source = Self.isBuffered ? try renderer.materialize(developed) : developed
                    let jpeg = try renderer.export(renderer.render(source, variant.adjustments), format: .jpeg, quality: 0.95)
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
                // Checked against an independent render: the same settings from a develop rendered into a buffer first,
                // which takes the lazy RAW decode out of the graph. A repeat can't catch a corruption that repeats.
                let reference = try renderer.export(
                    renderer.render(renderer.materialize(developed), variant.adjustments), format: .jpeg, quality: 0.95)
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
