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
/// `EMULSION_LOOK_REVIEW_SET=night-glow` renders the Night Glow halo options instead of the Tungsten 800 ones;
/// `EMULSION_LOOK_REVIEW_VARIANTS` (comma-separated names) renders only those.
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

    struct Variant {
        let name: String
        let adjustments: Adjustments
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
                Variant(name: "weaker", adjustments: seeded(glow) { $0.highlightEnergyStops -= 1 }),
                Variant(name: "default", adjustments: seeded(glow)),
                Variant(name: "stronger", adjustments: seeded(glow) { $0.highlightEnergyStops += 1 }),
            ]
        }
        return [
            Variant(name: "default-look", adjustments: seeded(Adjustments())),
            Variant(name: "tungsten800", adjustments: seeded(CuratedLooks.tungsten800)),
            Variant(name: "tungsten800-no-halo", adjustments: seeded(CuratedLooks.tungsten800) { $0.halation = 0 }),
            Variant(name: "tungsten800-weaker", adjustments: seeded(CuratedLooks.tungsten800) { $0.highlightEnergyStops -= 1 }),
            Variant(name: "tungsten800-stronger", adjustments: seeded(CuratedLooks.tungsten800) { $0.highlightEnergyStops += 1 }),
        ]
    }

    @Test func writesVariants() throws {
        let output = try #require(Self.environment["EMULSION_LOOK_REVIEW_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) })
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try #require(!Self.files.isEmpty, "set EMULSION_LOOK_REVIEW_FILES to colon-separated DNG paths")
        let renderer = try Renderer()
        for url in Self.files {
            let data = try Data(contentsOf: url)
            let name = url.deletingPathExtension().lastPathComponent
            let only = Self.environment["EMULSION_LOOK_REVIEW_VARIANTS"].map { Set($0.split(separator: ",").map(String.init)) }
            for variant in Self.variants(seed: ReviewRenders.seed(for: url.lastPathComponent)) where only?.contains(variant.name) ?? true {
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
                    let jpeg = try renderer.export(renderer.render(developed, variant.adjustments), format: .jpeg, quality: 0.95)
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
                let reference = try renderer.export(renderer.render(independent, variant.adjustments), format: .jpeg, quality: 0.95)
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
