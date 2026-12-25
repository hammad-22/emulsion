import CoreImage
import EmulsionCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import EmulsionKit

@MainActor
struct EditSessionTests {
    @Test func saveToPhotosPreservesDateAndMakesLocationOptIn() async throws {
        let context = CIContext()
        let cg = try #require(
            context.createCGImage(
                CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32)),
                from: CGRect(x: 0, y: 0, width: 32, height: 32)))
        let sourceData = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(sourceData, UTType.jpeg.identifier as CFString, 1, nil))
        let props: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:01 09:15:00"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 37.77, kCGImagePropertyGPSLatitudeRef: "N"],
        ]
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))

        let library = TestLibrary()
        let photo = try await library.store.add(sourceData as Data, fileExtension: "jpg")
        let session = EditSession(photo: photo, store: library.store)
        defer { session.close() }

        func readProps(_ data: Data) throws -> [CFString: Any] {
            let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            return try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        }

        let defaultProps = try readProps(try await session.exportData(format: .jpeg))
        let defaultExif = try #require(defaultProps[kCGImagePropertyExifDictionary] as? [CFString: Any])
        #expect(defaultExif[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:12:01 09:15:00")
        #expect(defaultProps[kCGImagePropertyGPSDictionary] == nil)

        let withLocationProps = try readProps(try await session.exportData(format: .jpeg, includeLocation: true))
        let gps = try #require(withLocationProps[kCGImagePropertyGPSDictionary] as? [CFString: Any])
        #expect(abs(((gps[kCGImagePropertyGPSLatitude] as? Double) ?? 0) - 37.77) < 1e-3)
    }

    @Test func closeWritesTheLastChangeAtOnce() async throws {
        let library = TestLibrary()
        let session = EditSession(photo: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"), store: library.store)

        session.adjustments.exposure = 1.5
        session.close()

        #expect(library.reopened().photos.first?.adjustments.exposure == 1.5)
    }

    /// Save to Photos develops with the session's export tuning, so the lab saves what it shows; approved by default.
    @Test func saveToPhotosDevelopsWithTheExportTuning() async throws {
        let library = TestLibrary()
        let session = EditSession(photo: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"), store: library.store)
        defer { session.close() }
        session.adjustments.grain = 0.5
        let approved = try await session.exportData(format: .jpeg)
        #expect(
            approved == (try await library.store.renderService.export(session.url, session.adjustments, format: .jpeg)))

        var coarseGrain = LabTuning()
        coarseGrain.grain.cellScale = 3
        session.exportTuning = coarseGrain
        let tuned = try await session.exportData(format: .jpeg)
        #expect(
            tuned
                == (try await library.store.renderService.export(
                    session.url, session.adjustments, format: .jpeg, tuning: coarseGrain)))
        #expect(tuned != approved)
    }

    @Test func changesSaveOnceSlidersRest() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let session = EditSession(photo: photo, store: library.store)

        session.adjustments.warmth = 0.5
        let pendingSave = try #require(session.pendingSave)
        #expect(library.store.photo(photo.id)?.adjustments.warmth == 0, "not written mid-drag")
        await pendingSave.value

        #expect(library.store.photo(photo.id)?.adjustments.warmth == 0.5)
    }

    /// A photo keeps its stored seed, including one from before 23-bit seeds (below 1024).
    @Test func resetKeepsTheGrainPattern() async throws {
        let library = TestLibrary()
        let added = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        var older = added.adjustments
        older.seed = 72
        library.store.update(added.id, adjustments: older)
        let photo = try #require(library.store.photo(added.id))
        let session = EditSession(photo: photo, store: library.store)
        #expect(!session.isEdited)
        session.adjustments.grain = 1

        session.reset()

        #expect(session.adjustments == photo.adjustments)
        #expect(!session.isEdited)
    }

    @Test func resetReturnsTheWhiteBalanceToAsShot() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng")
        let session = EditSession(photo: photo, store: library.store)
        session.adjustments.whiteBalance = CameraWhiteBalance(temperature: 3200, tint: 0)
        #expect(session.isEdited)

        session.reset()

        #expect(session.adjustments.whiteBalance == nil)
    }

    @Test func aSessionIsEditedUntilReset() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let session = EditSession(photo: photo, store: library.store)
        #expect(!session.isEdited)
        #expect(!photo.isEdited)

        session.adjustments.exposure = 1
        session.close()
        #expect(session.isEdited)
        #expect(library.store.photo(photo.id)?.isEdited == true)

        session.reset()
        #expect(!session.isEdited)
    }

    @Test func aRAWPhotoLearnsItsAsShotWhiteBalance() async throws {
        let library = TestLibrary()
        let raw = EditSession(
            photo: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"), store: library.store)
        let jpeg = EditSession(photo: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"), store: library.store)
        #expect(raw.asShotWhiteBalance == nil, "not read until the editor asks")

        await raw.editorAppeared()
        await jpeg.editorAppeared()

        let asShot = try #require(raw.asShotWhiteBalance)
        #expect(abs(asShot.temperature - TestRAW.taggedKelvin) < TestRAW.asShotTemperatureTolerance)
        #expect(jpeg.asShotWhiteBalance == nil, "white balance doesn't apply to a photo that isn't RAW")
    }

    @Test func draggingWhiteBalanceBackToAsShotLeavesThePhotoUnedited() async throws {
        let library = TestLibrary()
        let session = EditSession(
            photo: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"), store: library.store)
        await session.editorAppeared()
        let temperature = try #require(AdjustmentGroup.whiteBalance.controls(whiteBalanceAsShot: session.asShotWhiteBalance).first)
        let asShotValue = session.adjustments[keyPath: temperature.keyPath]

        session.adjustments[keyPath: temperature.keyPath] = asShotValue + 40
        #expect(session.isEdited)
        session.adjustments[keyPath: temperature.keyPath] = asShotValue
        #expect(!session.isEdited)
    }

    @Test func anEditorThatLeftBeforeItsTaskRanDoesNotOpenThePhoto() async throws {
        let library = TestLibrary()
        let session = EditSession(
            photo: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"), store: library.store)
        let service = library.renderService
        session.close()
        await service.close(session.url).value

        let task = Task { await session.editorAppeared() }
        task.cancel()
        await task.value

        _ = try await service.image(session.url, session.adjustments, maxDimension: 900)
        #expect(await service.keptDecoderURL == nil)
    }

    @Test func aRAWFileGetsWhiteBalanceEvenIfAnOldRecordSaysNotRAW() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng")
        let old = PhotoRecord(id: photo.id, created: photo.created, fileName: photo.fileName, isRAW: false, adjustments: photo.adjustments)
        let session = EditSession(photo: old, store: library.store)

        await session.editorAppeared()

        #expect(session.asShotWhiteBalance != nil)
    }

    @Test func theOpenPhotoKeepsItsDecoderUntilTheSessionCloses() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng")
        let session = EditSession(photo: photo, store: library.store)
        let service = library.renderService

        _ = try await service.image(session.url, session.adjustments, maxDimension: 900)
        #expect(await service.keptDecoderURL == session.url)

        session.save()
        session.adjustments.exposure = 1
        _ = try await service.image(session.url, session.adjustments, maxDimension: 900)
        #expect(await service.keptDecoderURL == session.url, "saving (the Mac window going inactive) keeps it")

        session.close()
        await service.close(session.url).value
        #expect(await service.keptDecoderURL == nil)
        #expect(library.store.photo(photo.id)?.adjustments.exposure == 1)

        await session.editorAppeared()
        _ = try await service.image(session.url, session.adjustments, maxDimension: 1200)
        #expect(await service.keptDecoderURL == session.url, "an editor that comes back is open again")
    }
}
