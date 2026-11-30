import CoreImage
import Foundation
import Testing
import simd

@testable import EmulsionCore
@testable import EmulsionFixtures

/// Halation rims on real scenes of known radiance (MOV-158): phone-like views of CC0 HDR panoramas
/// (`Tools/highlight-truth/export_views.py`), captured through `SimulatedSensor` with dark frames {5, 10}
/// (`HighlightCapture`), rendered with Night Glow and Tungsten 800 at halation 0, the look's estimate (no map) and the
/// measured map (true light) at each return constant in `measuredReturns`, and measured per clipped region against the
/// owner's film (docs/FILM-THEORY.md §6.1). The views' exposure is a simulated meter, so every number is a simulation.
///
/// Opt-in: `EMULSION_HDRI_VIEWS` is the folder with `views.json`; `EMULSION_HDRI_RENDER_DIR` (never inside the repo)
/// also writes JPEGs, contact sheets and a crop of every visible rim the report lists; `EMULSION_HDRI_VIEW_FILTER`
/// (comma-separated) keeps only views whose file contains one of its parts; `EMULSION_HDRI_MEASURED_RETURNS`
/// (comma-separated, default 0.005 and `Halation.measuredMaxReturn`) sets the measured variants. Rims are measured
/// without grain, as `MeasuredHalationOutcomeTests` does; the images carry grain, one seed per view
/// (`Adjustments.grainSeed(forName:)`) shared by its variants. Nothing it reads or writes belongs in the repo.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EMULSION_HDRI_VIEWS"] != nil), .serialized)
struct HDRISceneRenders {
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }
    static var viewsDirectory: URL? { environment["EMULSION_HDRI_VIEWS"].map { URL(fileURLWithPath: $0, isDirectory: true) } }
    static var renderDirectory: URL? { environment["EMULSION_HDRI_RENDER_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } }

    static let darkFrames = [5.0, 10.0]
    /// The measured path's `Renderer.measuredMaxReturn` per variant; the report's "measured" column is the engine's own.
    static let measuredReturns: [Double] =
        environment["EMULSION_HDRI_MEASURED_RETURNS"]?.split(separator: ",").compactMap { Double($0) }
        ?? [Halation.maxReturn, Halation.measuredMaxReturn]
    static var lookReturnIndex: Int { measuredReturns.firstIndex(of: Halation.measuredMaxReturn) ?? measuredReturns.count - 1 }
    /// The 100% crop of a contact sheet, pixels.
    static let cropSize = (width: 1024, height: 768)
    /// The crop of each listed visible rim, pixels.
    static let rimCropSize = 384
    static let maxRimCrops = 12

    struct Manifest: Decodable {
        let width: Int
        let height: Int
        let clipLevel: Double
        let views: [View]

        struct View: Decodable {
            let id: String
            let file: String
            let scene: String
            let exposureScale: Double

            var name: String { (file as NSString).deletingPathExtension }
            var isNight: Bool { scene == "night" }
        }
    }

    static let looks: [(name: String, adjustments: Adjustments)] = [
        ("Night Glow", CuratedLooks.nightGlow), ("Tungsten 800", CuratedLooks.tungsten800),
    ]

    @Test func rimsOnRealScenes() throws {
        let directory = try #require(Self.viewsDirectory)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let manifest = try decoder.decode(Manifest.self, from: Data(contentsOf: directory.appending(path: "views.json")))
        try #require(abs(manifest.clipLevel - HighlightTruthScenes.clipLevel) < 1e-9, "the views' clip must be the capture's")
        if let output = Self.renderDirectory { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
        let filter = Self.environment["EMULSION_HDRI_VIEW_FILTER"].map { $0.split(separator: ",").map(String.init) }
        let renderers = try Self.measuredReturns.map { try Renderer(measuredMaxReturn: $0) }
        var results: [RegionResult] = []
        var viewLines: [String] = []
        for view in manifest.views where filter.map({ $0.contains(where: view.file.contains) }) ?? true {
            let truth = try Self.truth(directory.appending(path: view.file), count: manifest.width * manifest.height)
            let scene = HighlightTruthScenes.Scene(
                name: view.name, width: manifest.width, height: manifest.height, truth: truth, regions: [])
            let capture = scene.capture(darkFrames: Self.darkFrames, addsNoise: true)
            let regions = ClippedRegions(capture: capture, truth: truth, width: scene.width, height: scene.height, isNight: view.isNight)
            let image = MeasuredHalationTests.image(capture.main, width: scene.width, height: scene.height, space: Fixtures.linearSRGB)
            let estimated = Negative(image: image, contract: .sceneReferred, clipLevel: HighlightTruthScenes.clipLevel)
            let measured = estimated.withHighlightEnergy(capture.map)
            for (lookName, look) in Self.looks {
                var a = look
                a.grain = 0
                let measurement = try Self.measure(regions, estimated: estimated, measured: measured, renderers: renderers, look: a)
                results += regions.regions.indices.map { i in
                    RegionResult(
                        view: view.name, look: lookName, region: regions.regions[i], plain: measurement.plain[i],
                        estimate: measurement.estimate[i], measured: measurement.measured.map { $0[i] })
                }
                let atLook = measurement.measured[Self.lookReturnIndex]
                viewLines.append(
                    String(
                        format: "  %@ %@: %d regions (%d specks dropped), max rim %.1f | %.1f, frame-mean added red %.3f | %.3f",
                        view.name, lookName, regions.regions.count, regions.droppedSpecks, measurement.estimate.map(\.peak).max() ?? 0,
                        atLook.map(\.peak).max() ?? 0, measurement.addedRed.estimate, measurement.addedRed.measured))
                if let output = Self.renderDirectory {
                    let largest = atLook.indices.max { atLook[$0].peak < atLook[$1].peak }
                    try Self.writeImages(
                        view: view.name, look: lookName, adjustments: look, estimated: estimated, measured: measured, renderers: renderers,
                        focus: largest.map { regions.regions[$0].center } ?? (scene.width / 2, scene.height / 2), to: output)
                }
            }
            if let output = Self.renderDirectory {
                try Self.writeRimCrops(
                    of: results.filter { $0.view == view.name }, measured: measured, renderer: renderers[Self.lookReturnIndex], to: output)
            }
            print("done \(view.name): \(regions.regions.count) regions")
        }
        try #require(!results.isEmpty, "no clipped regions in \(manifest.views.count) views")
        let report = (["Per view (estimate | measured at the engine's return):"] + viewLines + [""] + Self.report(results))
            .joined(separator: "\n")
        print(report)
        if let output = Self.renderDirectory {
            try report.write(to: output.appending(path: "report.txt"), atomically: true, encoding: .utf8)
        }
    }

    /// The view's exposed light (linear sRGB primaries, top row first), from little-endian float32 RGB.
    static func truth(_ url: URL, count: Int) throws -> [SIMD3<Float>] {
        let data = try Data(contentsOf: url)
        try #require(data.count == count * 3 * MemoryLayout<Float>.size, "\(url.lastPathComponent): wrong size")
        return data.withUnsafeBytes { raw in
            func value(_ i: Int) -> Float {
                Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 4 * i, as: UInt32.self)))
            }
            return (0..<count).map { SIMD3(value(3 * $0), value(3 * $0 + 1), value(3 * $0 + 2)) }
        }
    }

    struct Measurement {
        var plain: [Rim] = []
        var estimate: [Rim] = []
        /// Per measured return, per region.
        var measured: [[Rim]] = []
        var addedRed = (estimate: 0.0, measured: 0.0)
    }

    /// Rims of every region for the look without its clipped-light boost and with its estimate (each against the
    /// estimate's render at halation 0), and with the measured map at each return (against the map's render at halation
    /// 0, which already has the true light).
    static func measure(
        _ regions: ClippedRegions, estimated: Negative, measured: Negative, renderers: [Renderer], look: Adjustments
    ) throws -> Measurement {
        var off = look
        off.halation = 0
        let reference = try Redness(estimated, off, regions: regions)
        var plainLook = look
        plainLook.highlightEnergyStops = 0
        var result = Measurement()
        result.plain = regions.rims(try Redness(estimated, plainLook, regions: regions), over: reference)
        let estimate = try Redness(estimated, look, regions: regions)
        result.estimate = regions.rims(estimate, over: reference)
        result.addedRed.estimate = estimate.meanRed - reference.meanRed
        let measuredReference = try Redness(measured, off, regions: regions)
        for (index, renderer) in renderers.enumerated() {
            let rendered = try Redness(measured, look, regions: regions, renderer: renderer)
            result.measured.append(regions.rims(rendered, over: measuredReference))
            if index == lookReturnIndex { result.addedRed.measured = rendered.meanRed - measuredReference.meanRed }
        }
        return result
    }

    /// Red excess R − (G + B)/2 in display codes, top row first, and the frame's mean red code.
    struct Redness {
        let values: [Double]
        let meanRed: Double

        init(_ negative: Negative, _ a: Adjustments, regions: ClippedRegions, renderer: Renderer = EmulsionTestCase.sharedRenderer) throws {
            let codes = EmulsionTestCase.codes(try renderer.render(negative, a))
            let (width, height) = (regions.width, regions.height)
            var values = [Double](repeating: 0, count: codes.count)
            var red = 0.0
            for y in 0..<height {
                for x in 0..<width {
                    let c = codes[(height - 1 - y) * width + x]
                    values[y * width + x] = c.x - (c.y + c.z) / 2
                    red += c.x
                }
            }
            self.values = values
            meanRed = red / Double(codes.count)
        }
    }

    /// `<view>.<look>.estimate.jpg` and `.measured-<return>.jpg` (full view, with grain), and `<view>.<look>.sheet.jpg`:
    /// halation 0 | estimate | measured at each return, at whole-view size over a 100% crop of each around `focus`
    /// (pixels, top row first).
    static func writeImages(
        view: String, look: String, adjustments: Adjustments, estimated: Negative, measured: Negative, renderers: [Renderer],
        focus: (x: Int, y: Int), to output: URL
    ) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        var a = adjustments
        a.seed = Adjustments.grainSeed(forName: view)
        var off = a
        off.halation = 0
        let measuredTiles = try renderers.map { try $0.render(measured, a) }
        let tiles = [try renderer.render(estimated, off), try renderer.render(estimated, a)] + measuredTiles
        let stem = "\(view).\(look.replacingOccurrences(of: " ", with: "-").lowercased())"
        try renderer.export(tiles[1], format: .jpeg, quality: 0.9).write(to: output.appending(path: "\(stem).estimate.jpg"))
        for (k, tile) in zip(measuredReturns, measuredTiles) {
            try renderer.export(tile, format: .jpeg, quality: 0.9).write(to: output.appending(path: "\(stem).measured-\(k).jpg"))
        }
        let (width, height) = (tiles[0].extent.width, tiles[0].extent.height)
        let crop = CGRect(
            x: min(max(CGFloat(focus.x - cropSize.width / 2), 0), width - CGFloat(cropSize.width)),
            y: min(max(height - CGFloat(focus.y) - CGFloat(cropSize.height / 2), 0), height - CGFloat(cropSize.height)),
            width: CGFloat(cropSize.width), height: CGFloat(cropSize.height))
        let columns = CGFloat(tiles.count)
        var sheet = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: columns * width, height: height + crop.height))
        for (i, tile) in tiles.enumerated() {
            sheet = tile.transformed(by: CGAffineTransform(translationX: CGFloat(i) * width, y: crop.height)).composited(over: sheet)
            let detail = tile.cropped(to: crop).transformed(
                by: CGAffineTransform(translationX: CGFloat(i) * crop.width - crop.minX, y: -crop.minY))
            sheet = detail.composited(over: sheet)
        }
        try renderer.export(sheet, format: .jpeg, quality: 0.9).write(to: output.appending(path: "\(stem).sheet.jpg"))
    }

    /// `rims/<view>.<look>.<n>.jpg`: the measured render (the engine's return) at halation 0 | on, side by side, at 100%
    /// around each of the `maxRimCrops` largest regions `visibleRims` lists.
    static func writeRimCrops(of results: [RegionResult], measured: Negative, renderer: Renderer, to output: URL) throws {
        let listed = visibleRims(results).prefix(maxRimCrops)
        guard !listed.isEmpty else { return }
        let folder = output.appending(path: "rims")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (n, result) in listed.enumerated() {
            guard let look = looks.first(where: { $0.name == result.look })?.adjustments else { continue }
            var a = look
            a.grain = 0
            var off = a
            off.halation = 0
            let tiles = [try renderer.render(measured, off), try renderer.render(measured, a)]
            let (width, height) = (tiles[0].extent.width, tiles[0].extent.height)
            let side = CGFloat(rimCropSize)
            let crop = CGRect(
                x: min(max(CGFloat(result.region.center.x) - side / 2, 0), width - side),
                y: min(max(height - CGFloat(result.region.center.y) - side / 2, 0), height - side), width: side, height: side)
            var pair = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 2 * side, height: side))
            for (i, tile) in tiles.enumerated() {
                pair = tile.cropped(to: crop).transformed(
                    by: CGAffineTransform(translationX: CGFloat(i) * side - crop.minX, y: -crop.minY)
                ).composited(over: pair)
            }
            let stem = "\(result.view).\(result.look.replacingOccurrences(of: " ", with: "-").lowercased())"
            try renderer.export(pair, format: .jpeg, quality: 0.9).write(to: folder.appending(path: "\(stem).\(n).jpg"))
        }
    }
}
