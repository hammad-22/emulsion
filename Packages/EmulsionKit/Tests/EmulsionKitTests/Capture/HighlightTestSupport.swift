import EmulsionCore
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionKit

/// Synthetic captures for the measured clipped highlights (MOV-158): `HighlightTruthScenes.nightLamps` as a linear
/// "ProRAW" main frame and Bayer dark frames, camera value 1 at the scene's clip level, as the engine's own file tests.
enum HighlightCaptures {
    private static let camera = SyntheticDNG.sRGBCameraFromXYZ
    private static let neutral = SyntheticDNG.neutral(chromaticity: SyntheticDNG.d65Chromaticity, cameraFromXYZ: camera)
    static let scene = HighlightTruthScenes.nightLamps()
    static let main = dng(.linearRGB, stops: 0)

    static func dng(_ mosaic: SyntheticDNG.Mosaic, stops: Double) -> Data {
        let light = stops == 0 ? scene.truth : scene.darkTruth
        let scale = exp2(-stops) / HighlightTruthScenes.clipLevel
        return SyntheticDNG(mosaic: mosaic, width: scene.width, height: scene.height, asShotNeutral: neutral, cameraFromXYZ: camera)
            .data { x, y in SyntheticDNG.camera(linearSRGB: SIMD3<Double>(light[y * scene.width + x]) * scale, cameraFromXYZ: camera) }
    }

    static var nightLamps: MockCameraSource.CannedCapture {
        MockCameraSource.CannedCapture(main: main, fileExtension: "dng") { stops in dng(.bayerRGGB, stops: stops) }
    }

    static let gainMapStill = GainMapFixtures.isoGainMap(.heic, encoder: .coreImage)
}

extension TestLibrary {
    /// Takes a photo with `bracket` on a stand-in camera and waits for its measurement.
    func captureWithDarkFrames(
        _ bracket: HighlightBracket = .twoFrames, source: MockCameraSource = MockCameraSource(canned: HighlightCaptures.nightLamps)
    ) async throws -> PhotoRecord {
        settings.highlightBracket = bracket
        let camera = camera(source)
        await camera.start()
        await camera.capture()
        let photo = try #require(camera.lastCapture)
        await store.highlightMeasurement(of: photo.id)?.value
        return try #require(store.photo(photo.id))
    }

    /// Every file in the library folder.
    var storedFileNames: Set<String> {
        get throws { Set(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) }
    }
}
