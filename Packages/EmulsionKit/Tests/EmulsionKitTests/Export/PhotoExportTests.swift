import EmulsionCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import EmulsionKit

@MainActor
struct PhotoExportTests {
    /// HEIC on the Mac and on a device only: under the load of the whole suite the Simulator's HEIC encoder locks up for good,
    /// which froze CI's iOS job. The UI tests save HEIC from the app in the Simulator.
    #if targetEnvironment(simulator)
        private nonisolated static let formats: [(Renderer.ExportFormat, UTType, Int)] = [(.jpeg, .jpeg, 8)]
    #else
        private nonisolated static let formats: [(Renderer.ExportFormat, UTType, Int)] = [(.heic, .heic, 10), (.jpeg, .jpeg, 8)]
    #endif

    @Test(arguments: formats)
    func theSharedFileIsTheEditInTheChosenFormat(_ format: Renderer.ExportFormat, _ type: UTType, _ bitDepth: Int) async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let session = EditSession(photo: photo, store: library.store)
        defer { session.close() }
        let export = PhotoExport(session: session, format: format, includeLocation: false)
        #expect(export.exportedContentTypes() == [type])
        session.adjustments.exposure = 1

        let data = try await export.exported(as: type)

        #expect(data == (try await session.exportData(format: format)), "with the edit made since the button was drawn")
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == type.identifier)
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyProfileName] as? String == "Display P3")
        #expect(properties[kCGImagePropertyDepth] as? Int == bitDepth)
    }

    @Test(arguments: [false, true])
    func theSharedFileHasTheLocationOnlyWhenChosen(includeLocation: Bool) async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.located(), fileExtension: "jpg")
        let session = EditSession(photo: photo, store: library.store)
        defer { session.close() }

        let data = try await PhotoExport(session: session, format: .jpeg, includeLocation: includeLocation).exported(as: .jpeg)

        #expect((try TestPhoto.properties(of: data)[kCGImagePropertyGPSDictionary] != nil) == includeLocation)
    }

    @Test func anImportedPhotosFileIsNamedForItsOwnCaptureTime() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.located(), fileExtension: "jpg")
        let session = EditSession(photo: photo, store: library.store)
        defer { session.close() }

        let file = try await PhotoExport(session: session, format: .jpeg, includeLocation: false).write()

        #expect(file.lastPathComponent == "Emulsion 2026-12-01 09.15.00.jpeg")
    }

    @Test func aFileWithoutACaptureTimeIsNamedForWhenThePhotoWasAdded() throws {
        let created = try Date("2026-03-04T15:06:07Z", strategy: .iso8601)
        let photo = PhotoRecord(id: UUID(), created: created, fileName: "a.jpg", isRAW: false, adjustments: Adjustments())
        #expect(
            PhotoExport.fileName(of: photo, exportedAs: TestPhoto.jpeg, format: .heic, timeZone: .gmt)
                == "Emulsion 2026-03-04 15.06.07.heic")
        #expect(PhotoExport.fileName(of: photo, exportedAs: TestPhoto.jpeg, format: .jpeg, timeZone: .gmt).hasSuffix(".jpeg"))
    }

    @Test func writingAFileRemovesOnlyOldOnes() async throws {
        let parent = URL.temporaryDirectory.appending(path: "ExportFolderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let old = try await ExportFolder.write(Data([1]), named: "old.heic", in: parent)
        let recent = try await ExportFolder.write(Data([2]), named: "recent.heic", in: parent)
        let age = TimeInterval(ExportFolder.lifetime.components.seconds) + 60
        try FileManager.default.setAttributes(
            [.modificationDate: Date.now.addingTimeInterval(-age)],
            ofItemAtPath: old.deletingLastPathComponent().path(percentEncoded: false))

        let new = try await ExportFolder.write(Data([3]), named: "new.heic", in: parent)

        #expect(!FileManager.default.fileExists(atPath: old.path(percentEncoded: false)))
        #expect(try Data(contentsOf: recent) == Data([2]))
        #expect(try Data(contentsOf: new) == Data([3]))
    }
}
