import EmulsionCore
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionKit

/// Mac timing of a slider drag through `RenderService`, as the editor makes it: one render per
/// slider step at an editor-sized preview, each waiting for the last. Opt-in: EMULSION_PERF=1.
/// The files are synthetic and uncompressed, so the decode isn't a real ProRAW's (JPEG XL).
@MainActor @Suite(.serialized)
struct SliderDragProbe {
    private static let steps = 30
    private static let rounds = 5
    private static let previewPixels: CGFloat = 1600

    @Test(.enabled(if: ProcessInfo.processInfo.environment["EMULSION_PERF"] != nil), arguments: SyntheticDNG.Mosaic.allCases)
    func updatesPerSecond(mosaic: SyntheticDNG.Mosaic) async throws {
        let library = TestLibrary()
        // 12 MP (4032 × 3024), with a gain table so the develop measures an exposure anchor.
        let chart = RAWDevelopChart.chart(cell: 504)
        let raw = RAWDevelopChart.dng(mosaic, chart: chart, profile: SyntheticDNG.Profile(gainTableGain: 4))
        let photo = try await library.store.add(raw, fileExtension: "dng")
        let url = library.store.url(for: photo)
        let service = library.renderService
        let session = EditSession(photo: photo, store: library.store)
        defer { session.close() }

        let clock = ContinuousClock()
        let open = try await clock.measure { _ = try await service.image(url, .init(), maxDimension: Self.previewPixels) }

        /// Median updates per second over `rounds` drags of `steps` renders each, `change` setting each step's value
        /// (0…1) on `base`.
        func drag(_ base: Adjustments, _ change: (inout Adjustments, Double) -> Void) async throws -> Double {
            var rates: [Double] = []
            for round in 0..<Self.rounds {
                let duration = try await clock.measure {
                    for step in 1...Self.steps {
                        // A different value every round, so no step is a cached develop.
                        var adjustments = base
                        change(&adjustments, (Double(round) + Double(step) / Double(Self.steps)) / Double(Self.rounds))
                        _ = try await service.image(url, adjustments, maxDimension: Self.previewPixels)
                    }
                }
                rates.append(Double(Self.steps) / (duration / .seconds(1)))
            }
            return rates.sorted()[Self.rounds / 2]
        }
        func warmth(_ a: inout Adjustments, _ amount: Double) { a.warmth = amount }
        func whiteBalance(_ a: inout Adjustments, _ amount: Double) {
            a.whiteBalance = CameraWhiteBalance(temperature: 3000 + 6000 * amount, tint: 0)
        }
        let printerLights = try await drag(Adjustments(), warmth)
        let whiteBalanceDrag = try await drag(Adjustments(), whiteBalance)
        // The clipped-highlight estimate (MOV-148): the first render starts the full-size measurement, the drags use it.
        let estimate = Adjustments.clippedHighlightEstimate
        let estimateOn = try await clock.measure { _ = try await service.image(url, estimate, maxDimension: Self.previewPixels) }
        await service.clippedLightMeasurement(for: url)?.value
        let measurement = await service.lastClippedLightMeasurement
        let estimateWarmth = try await drag(estimate, warmth)
        let estimateWhiteBalance = try await drag(estimate, whiteBalance)
        // The same halation without the estimate: what a drag with it should match.
        var halation = estimate
        halation.highlightEnergyStops = 0
        let halationWhiteBalance = try await drag(halation, whiteBalance)
        // The Tungsten 800 look with a light leak (MOV-150): dragging the leak itself, and Warmth with the leak at 0.6.
        let tungsten800 = try #require(CuratedLooks.recipes.first { $0.adjustments.stock == .tungsten }).adjustments
        var leaked = tungsten800
        (leaked.lightLeak, leaked.lightLeakVariation) = (0.6, 4)
        let tungstenWarmth = try await drag(tungsten800, warmth)
        let leakedWarmth = try await drag(leaked, warmth)
        let leakDrag = try await drag(leaked) { a, amount in a.lightLeak = amount }
        print(
            String(
                format:
                    "12 MP %@, %d px preview: open %.0f ms; Warmth drag %.0f updates/s; white balance drag %.0f updates/s (%d file reads)",
                "\(mosaic)", Int(Self.previewPixels), open / .milliseconds(1), printerLights, whiteBalanceDrag, await service.fileReadCount)
        )
        print(
            String(
                format:
                    "  clipped-highlight estimate on: first render %.0f ms, full-size measurement %.0f ms; Warmth drag %.0f updates/s; white balance drag %.0f updates/s (%.0f without the estimate)",
                estimateOn / .milliseconds(1), measurement / .milliseconds(1), estimateWarmth, estimateWhiteBalance, halationWhiteBalance))
        print(
            String(
                format: "  Tungsten 800: Warmth drag %.0f updates/s; with light leak 0.6 %.0f; light leak drag %.0f",
                tungstenWarmth, leakedWarmth, leakDrag))
    }
}
