import CoreImage
import EmulsionFixtures
import Testing
import simd

@testable import EmulsionCore

/// Checks shared by every medium's print-stage kernels: photo paper and slide film.
enum PrintStageChecks {
    static let scenes: [SIMD3<Float>] = stride(from: -12.0, through: 10, by: 0.25).flatMap { stops in
        SyntheticPaper.tints.map { $0 * Float(0.18 * pow(2, stops)) }
    }
    static let display: [SIMD3<Float>] = [[0.18, 0.18, 0.18], [0.45, 0.3, 0.22], [0.15, 0.25, 0.4], [0.7, 0.7, 0.7]]

    /// Gray and three tints, −8 to +5 stops from mid-gray, for proof renders.
    static func wedge() -> CIImage {
        let (width, rowHeight) = (1080, 60)
        let tints = SyntheticPaper.tints
        return Fixtures.image(width: width, height: rowHeight * tints.count, space: SceneFixtures.linearP3) { x, y in
            tints[y / rowHeight] * Float(0.18 * exp2(-8 + 13 * Double(x) / Double(width - 1)))
        }
    }

    /// Display-linear P3, over the colors the kernels' gamut fit leaves alone, which must be more than `minimumShare`.
    static func expectGPUMatchesSwift(
        _ model: FilmModel, lights: SIMD3<Double> = .zero, exposure: Double = 0, saturation: Double = 1, minimumShare: Double
    ) throws {
        let kernels = EmulsionTestCase.kernels
        let shown = try SyntheticPaper.linearP3(scenes) { image in
            try kernels.run(
                kernels.printing(on: model).filmSystemPlain, image.extent,
                [image] + model.kernelArguments(lights: lights, exposure: exposure, saturation: saturation))
        }
        var worst = 0.0
        var compared = 0
        for (scene, gpu) in zip(scenes, shown) {
            let swift = model.render(SIMD3<Double>(scene) * pow(2, exposure), lights: lights, saturation: saturation)
            guard simd_abs(ReferenceFit.fit(swift) - swift).max() < 1e-6 else { continue }
            worst = max(worst, simd_abs(gpu - swift).max())
            compared += 1
        }
        #expect(Double(compared) > Double(scenes.count) * minimumShare, "only \(compared) of \(scenes.count) compared")
        #expect(worst < 1e-5, "largest difference \(worst) over \(compared)")
    }

    static func expectDisplayInversionMatchesSwift(_ model: FilmModel) throws {
        let kernels = EmulsionTestCase.kernels
        let scenes = try SyntheticPaper.linearP3(display) { image in
            try kernels.run(kernels.printing(on: model).displayToScene, image.extent, [image] + model.displayToSceneArguments())
        }
        for (value, scene) in zip(display, scenes) {
            let expected = model.sceneEstimate(fromDisplay: SIMD3<Double>(value))
            for c in 0..<3 { #expect(abs(scene[c] / expected[c] - 1) < 1e-3, "\(value): \(scene) vs \(expected)") }
        }
    }
}
