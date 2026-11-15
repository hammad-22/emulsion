import Foundation
import Testing

@testable import EmulsionCore

/// Full-resolution renders of named look variants for tuning a look (MOV-148): every DNG in
/// `EMULSION_LOOK_REVIEW_FILES` (colon-separated paths) is developed at full size, at each variant's develop white
/// balance, and written as a Display P3 JPEG (quality 0.95), `<file>.<variant>.jpg`, into `EMULSION_LOOK_REVIEW_DIR`.
/// `EMULSION_LOOK_REVIEW_MAX_DIMENSION` (pixels, long edge) renders a preview instead, as the editor does: a draft
/// develop at that size, made a preview with the clipped light of a full-size develop (`Renderer.preview`). Full size by
/// default.
/// Opt-in, so CI and plain `swift test` skip it; nothing it writes belongs in the repo (the files may carry any
/// licence, so their renders stay local).
///
/// Full-size renders can come back with corrupted tiles (MOV-147), so each variant is rendered until two renders are
/// byte-identical, at most `maximumRenders` times; the test fails when no two agree.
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

    /// The variants, each with grain seed 7 so files differ only by the look.
    static var variants: [(name: String, adjustments: Adjustments)] {
        func seeded(_ a: Adjustments, _ change: (inout Adjustments) -> Void = { _ in }) -> Adjustments {
            var a = a
            a.seed = 7
            change(&a)
            return a
        }
        return [
            ("default-look", seeded(Adjustments())),
            ("tungsten800", seeded(CuratedLooks.tungsten800)),
            ("tungsten800-halation-A-subtle", seeded(CuratedLooks.tungsten800) { $0.highlightEnergyStops = 1 }),
            ("tungsten800-halation-B-medium", seeded(CuratedLooks.tungsten800) { $0.highlightEnergyStops = 2 }),
            ("tungsten800-halation-C-stronger", seeded(CuratedLooks.tungsten800) { $0.highlightEnergyStops = 3 }),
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
            for variant in Self.variants {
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
                try agreed.write(to: file)
                print("\(file.lastPathComponent): " + Self.report(developed, balance: balance, renders: renders.count))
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
