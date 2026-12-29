import CoreImage
import EmulsionFixtures
import XCTest

@testable import EmulsionCore

/// Mac timing of the full render at preview, 12 MP and 48 MP. Opt-in: EMULSION_PERF=1.
final class PerformanceProbe: XCTestCase {
    func testTimings() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EMULSION_PERF"] != nil, "set EMULSION_PERF=1 to run")
        let r = try Renderer()
        var a = Adjustments()
        a.grain = 0.5
        a.halation = 0.5
        a.shadows = 0.3
        a.highlights = 0.3
        a.seed = 2
        for (w, h) in [(1600, 1200), (4032, 3024), (8064, 6048)] {
            let scene = Self.upscaled(w, h, SceneFixtures.linear) { x, y in SIMD3(Float(x) / 16, Float(y) / 24, 0.18) }
            // Clipped at 2.0, so the Tungsten 800 look's clipped-highlight estimate is timed on its live path.
            try time(r, Negative(image: scene, contract: .sceneReferred, clipLevel: 2), "", full: a, w, h)
            // A JPEG/HEIC: developed and materialized once (not timed), then rendered in full each time (no kept glow).
            let picture = Self.upscaled(w, h, DisplayFixtures.displayP3) { x, y in SIMD3(Float(x) / 63, Float(y) / 47, 0.5) }
            try time(r, try r.materialize(try r.developer.sceneFromDisplay(picture)).withoutGlowCache, "display-referred ", full: a, w, h)
            // A viewfinder frame: estimated every frame, by the preview inverse or the per-pixel solve.
            try time(r, r.developer.viewfinderNegative(from: picture), "viewfinder ", full: a, w, h)
            let solved = try r.developer.sceneFromDisplay(picture).image
            try time(r, Negative(image: solved, contract: .previewEstimate), "viewfinder via per-pixel solve ", full: a, w, h)
        }
    }

    private func time(_ r: Renderer, _ neg: Negative, _ kind: String, full a: Adjustments, _ w: Int, _ h: Int) throws {
        var tungsten800 = CuratedLooks.tungsten800
        tungsten800.seed = a.seed
        var withoutEstimate = tungsten800
        withoutEstimate.highlightEnergyStops = 0
        var leaked = tungsten800
        (leaked.lightLeak, leaked.lightLeakVariation) = (0.6, 4)
        var mixed = Adjustments.neutral
        mixed.colorMixer[.blue] = .init(hue: -0.3, saturation: 0.6, luminance: -0.8)
        var mixedTungsten800 = tungsten800
        mixedTungsten800.colorMixer = mixed.colorMixer
        for (label, adj) in [
            ("look only", Adjustments.neutral), ("look with the color mixer", mixed), ("full", a), ("tungsten 800", tungsten800),
            ("tungsten 800 without the clipped-highlight estimate", withoutEstimate), ("tungsten 800 with light leak 0.6", leaked),
            ("tungsten 800 with the color mixer", mixedTungsten800),
        ] {
            let times = try Self.milliseconds(runs: 5) {
                // Viewfinder frames go through the viewfinder's own render, as in the app.
                let cg = neg.contract == .previewEstimate ? try r.viewfinderImage(neg, adj) : try r.cgImage(try r.render(neg, adj))
                _ = cg.dataProvider?.data
            }
            print(String(format: "%dx%d %@%@: median %.1f ms (first %.1f)", w, h, kind, label, times.dropFirst().sorted()[2], times[0]))
        }
    }

    /// The digicam process (MOV-149) at its default look: a 1600 px preview, and a 12 MP source to its
    /// 5 MP frame as an export (with the JPEG round trip) and as a preview (without). Opt-in: EMULSION_PERF=1.
    func testDigicamTimings() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EMULSION_PERF"] != nil, "set EMULSION_PERF=1 to run")
        let r = try Renderer()
        var look = Adjustments()
        (look.process, look.grain, look.halation, look.seed) = (.digicam, DigicamLook.defaultNoise, DigicamLook.defaultProcessing, 2)
        for (w, h, label, intent) in [
            (1600, 1200, "preview", RenderIntent.preview), (4032, 3024, "12 MP → 5 MP export (JPEG)", .export),
            (4032, 3024, "12 MP → 5 MP as a preview (no JPEG)", .preview),
        ] {
            let scene = Self.upscaled(w, h, SceneFixtures.linear) { x, y in SIMD3(Float(x) / 16, Float(y) / 24, 0.18) }
            let negative = try r.materialize(Negative(image: scene, contract: .sceneReferred))
            let times = try Self.milliseconds(runs: 5) {
                let cg = try r.cgImage(try r.render(negative, look, intent: intent))
                _ = cg.dataProvider?.data
            }
            print(String(format: "digicam %dx%d %@: median %.1f ms (first %.1f)", w, h, label, times.dropFirst().sorted()[2], times[0]))
        }
    }

    /// The grain of a preview averaged from its photo's pixels (MOV-230) against the export's grain kernel run at the
    /// preview's size, and no grain, alternating so all see the same machine load. Opt-in: EMULSION_PERF=1.
    func testPreviewGrainTimings() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EMULSION_PERF"] != nil, "set EMULSION_PERF=1 to run")
        let r = try Renderer()
        var grain = Adjustments.neutral
        grain.grain = 0.35
        for longEdge in [256, 512, 1280, 1536, 1920, 2560] {
            let (w, h) = (longEdge, longEdge * 3 / 4)
            let picture = Self.upscaled(w, h, DisplayFixtures.displayP3) { x, y in SIMD3(Float(x) / 63, Float(y) / 47, 0.5) }
            let frame = r.developer.viewfinderNegative(from: picture)
            var preview = try r.materialize(Negative(image: frame.image, contract: .sceneReferred))
            let atItsSize = preview
            preview.photoLongEdge = Developer.captureLongEdge
            var unaveraged = frame
            unaveraged.photoLongEdge = nil
            let cases: [(String, Negative, Adjustments)] = [
                ("editor no grain", atItsSize, .neutral), ("editor export kernel", atItsSize, grain),
                ("editor preview kernel", preview, grain),
                ("viewfinder no grain", frame, .neutral), ("viewfinder export kernel", unaveraged, grain),
                ("viewfinder preview kernel", frame, grain),
            ]
            var times = [[Double]](repeating: [], count: cases.count)
            for _ in 0..<40 {
                for (i, (_, negative, look)) in cases.enumerated() {
                    times[i] += try Self.milliseconds(runs: 1) {
                        let isFrame = negative.contract == .previewEstimate
                        let cg = isFrame ? try r.viewfinderImage(negative, look) : try r.cgImage(try r.render(negative, look))
                        _ = cg.dataProvider?.data
                    }
                }
            }
            for ((label, _, _), all) in zip(cases, times) {
                let sorted = all.dropFirst(3).sorted()
                print(String(format: "GRAIN %dx%d %@: median %.2f ms (fastest %.2f)", w, h, label, sorted[sorted.count / 2], sorted[0]))
            }
        }
    }

    /// A slider drag at an editor preview (MOV-187), halation split from grain: each step rendered from the preview, which
    /// reuses its glow, and from the same preview without a cache, alternating so both see the same machine load.
    /// Opt-in: EMULSION_PERF=1.
    func testSliderDragGlowTimings() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EMULSION_PERF"] != nil, "set EMULSION_PERF=1 to run")
        let r = try Renderer()
        let (w, h, steps) = (1600, 1200, 40)
        let scene = Self.upscaled(w, h, SceneFixtures.linear) { x, y in SIMD3(Float(x) / 16, Float(y) / 24, 0.18) }
        let preview = try r.materialize(Negative(image: scene, contract: .sceneReferred, clipLevel: 2))
        let uncached = preview.withoutGlowCache
        var halation = Adjustments.neutral
        halation.halation = 0.5
        var grain = Adjustments.neutral
        grain.grain = 0.5
        var both = halation
        both.grain = 0.5
        let drags: [(String, (inout Adjustments, Double) -> Void)] = [
            ("Exposure (glow reused)", { $0.exposure = $1 }), ("Color (glow rebuilt)", { $0.color = $1 }),
        ]
        var load = [Double](repeating: 0, count: 3)
        getloadavg(&load, 3)
        print(String(format: "%dx%d, %d steps, load average %.0f", w, h, steps, load[0]))
        for (look, base) in [
            ("grain only", grain), ("halation only", halation), ("both", both), ("tungsten 800", CuratedLooks.tungsten800),
        ] {
            for (drag, change) in drags {
                var times: (kept: [Double], rebuilt: [Double]) = ([], [])
                for step in 0..<steps {
                    var a = base
                    change(&a, Double(step) / Double(steps))
                    func milliseconds(_ negative: Negative) throws -> Double {
                        try Self.milliseconds(runs: 1) { _ = try r.cgImage(try r.render(negative, a)).dataProvider?.data }[0]
                    }
                    if step.isMultiple(of: 2) {
                        times.rebuilt.append(try milliseconds(uncached))
                        times.kept.append(try milliseconds(preview))
                    } else {
                        times.kept.append(try milliseconds(preview))
                        times.rebuilt.append(try milliseconds(uncached))
                    }
                }
                // The first two steps of a drag see the key and keep the glow.
                let (kept, rebuilt) = (times.kept.dropFirst(2).sorted(), times.rebuilt.dropFirst(2).sorted())
                print(
                    String(
                        format: "%@, %@: median %.1f ms with the cache, %.1f ms without (fastest %.1f, %.1f)", look, drag,
                        kept[kept.count / 2], rebuilt[rebuilt.count / 2], kept[0], rebuilt[0]))
            }
        }
    }

    /// RAW develop without the exposure anchor (before), measuring it (after), given the anchor an
    /// earlier develop reported (known anchor, MOV-134), and at a white balance (MOV-10),
    /// developed and materialized, for the first DNG of each native size in EMULSION_RAW_SAMPLES.
    /// Opt-in: EMULSION_PERF=1.
    func testRAWDevelopTimings() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EMULSION_PERF"] != nil, "set EMULSION_PERF=1 to run")
        try XCTSkipUnless(RAWDevelopSupport.samplesFolders != nil, "set EMULSION_RAW_SAMPLES to run")
        let r = try Renderer()
        var seenSizes = Set<String>()
        var files: [(url: URL, data: Data, size: CGSize)] = []
        for url in try RAWDevelopSupport.sampleURLs() {
            let data = try Data(contentsOf: url)
            let size = try RAWDevelopSupport.filter(data).nativeSize
            if seenSizes.insert("\(size)").inserted { files.append((url, data, size)) }
        }
        let tungsten = CameraWhiteBalance(temperature: 3200, tint: 0)
        print("| File | Native size | Long edge | Variant | Median ms | First ms | Anchor |")
        print("| --- | --- | ---: | --- | ---: | ---: | ---: |")
        for (url, data, size) in files {
            let measured = try r.developer.develop(data, maxDimension: ExposureAnchor.thumbnailLongEdge).exposureAnchorStops
            let variants: [(name: String, anchor: ExposureAnchor.Choice, whiteBalance: CameraWhiteBalance?)] = [
                ("before", .none, nil), ("after", .measured, nil), ("known anchor", .known(stops: measured), nil),
                ("after, 3200 K", .measured, tungsten), ("known anchor, 3200 K", .known(stops: measured), tungsten),
            ]
            for edge in [CGFloat(1024), 1600, nil] {
                for variant in variants {
                    var anchor = 0.0
                    let times = try Self.milliseconds(runs: 4) {
                        let negative = try r.developer.develop(
                            data, maxDimension: edge, whiteBalance: variant.whiteBalance, anchor: variant.anchor)
                        _ = try r.materialize(negative)
                        anchor = negative.exposureAnchorStops
                    }
                    let median = times.dropFirst().sorted()[1]
                    print(
                        "| \(url.lastPathComponent) | \(Int(size.width))×\(Int(size.height)) | \(edge.map { "\(Int($0))" } ?? "full")"
                            + " | \(variant.name) | \(String(format: "%.0f", median))"
                            + " | \(String(format: "%.0f", times[0])) | \(String(format: "%+.3f", anchor)) |")
                }
            }
        }
    }

    /// A smooth 64×48 tile scaled up to the timed size.
    private static func upscaled(_ w: Int, _ h: Int, _ space: CGColorSpace, _ color: (Int, Int) -> SIMD3<Float>) -> CIImage {
        Fixtures.image(width: 64, height: 48, space: space, color)
            .samplingLinear().transformed(by: CGAffineTransform(scaleX: CGFloat(w) / 64, y: CGFloat(h) / 48))
            .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    }

    /// Wall-clock milliseconds of each of `runs` calls of `body`.
    private static func milliseconds(runs: Int, _ body: () throws -> Void) rethrows -> [Double] {
        try (0..<runs).map { _ in
            let start = ContinuousClock.now
            try body()
            return (ContinuousClock.now - start).milliseconds
        }
    }
}
