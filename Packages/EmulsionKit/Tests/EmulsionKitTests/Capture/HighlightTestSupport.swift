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

    #if os(macOS)
        static let gainMapStill = GainMapFixtures.isoGainMap(.heic, encoder: .coreImage)
    #else
        /// The Mac's `gainMapStill`, encoded ahead: CI's iOS runs stalled in the one test that encoded it in the Simulator,
        /// on the main thread. The blocked call was never caught, so the encoder is the suspect, not a confirmed cause.
        static let gainMapStill = Data(base64Encoded: encodedGainMapStill, options: .ignoreUnknownCharacters)
        private static let encodedGainMapStill = """
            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
            """
    #endif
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
