import CoreGraphics
import CoreImage
import EmulsionCore
import EmulsionFixtures
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import EmulsionKit

/// The path a photo takes through the app, from a file on disk to an exported file:
/// import, edit, export, relaunch, export again.
@MainActor
struct ImportExportJourneyTests {
    /// The Simulator's HEIC encoder can lock up while other tests run, which froze CI, so only the Mac run writes HEIC.
    private nonisolated static let encodesHEIC: Bool = {
        #if targetEnvironment(simulator)
            false
        #else
            true
        #endif
    }()

    enum Source: String, CaseIterable, CustomTestStringConvertible {
        case jpeg, heic, png, tiff, raw

        static let tested = allCases.filter { $0 != .heic || encodesHEIC }

        var testDescription: String { rawValue }

        func file() throws -> Data {
            switch self {
            case .jpeg: TestPhoto.detailedJPEG
            case .heic: try Self.reencoded(as: .heic)
            case .png: try Self.reencoded(as: .png)
            case .tiff: try Self.reencoded(as: .tiff)
            case .raw: TestPhoto.anchoredRAW
            }
        }

        private static func reencoded(as type: UTType) throws -> Data {
            let image = try decoded(TestPhoto.detailedJPEG).image
            let data = NSMutableData()
            let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            try #require(CGImageDestinationFinalize(destination))
            return data as Data
        }
    }

    @Test(arguments: Source.tested) func anImportedFileEditsExportsAndSurvivesARelaunch(_ source: Source) async throws {
        try await journey(try source.file())
    }

    @Test func aFileThatIsNotAPhotoIsRefusedAndLeavesNothingBehind() async throws {
        let library = TestLibrary()
        await #expect(throws: (any Error).self) { try await library.store.add(Data("not a photo".utf8)) }
        #expect(library.store.photos.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: library.folder.path).filter { !$0.hasSuffix(".json") }.isEmpty)
    }

    @Test(arguments: [
        SyntheticCameraRAW(), SyntheticCameraRAW(byteOrder: .littleEndian, layout: .nextDirectory, hasCR2Signature: true),
    ]) func aCameraRAWFileThatOnlyOpensAsItsPreviewIsRefusedAndLeavesNothingBehind(_ file: SyntheticCameraRAW) async throws {
        let library = TestLibrary()
        await #expect(throws: EmulsionError.unreadableCameraRAW) { try await library.store.add(file.data(), fileExtension: "nef") }
        #expect(library.store.photos.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: library.folder.path).filter { !$0.hasSuffix(".json") }.isEmpty)
    }

    @Test(arguments: SyntheticCameraRAW.Layout.allCases)
    func aTIFFWithMorePicturesImportsAsAnOrdinaryPhoto(_ layout: SyntheticCameraRAW.Layout) async throws {
        try await journey(SyntheticCameraRAW(layout: layout, content: .picture).data())
    }

    /// Full-size camera files stay out of the repository; point this at a folder of CC0 ones.
    private nonisolated static let cameraFiles: [URL] = {
        guard let folder = ProcessInfo.processInfo.environment["EMULSION_CC0_RAW"] else { return [] }
        let files = try? FileManager.default.contentsOfDirectory(at: URL(filePath: folder), includingPropertiesForKeys: nil)
        return (files ?? []).filter { $0.deletingPathExtension().lastPathComponent.hasSuffix("_CC0") }
    }()

    @Test(.enabled(if: !cameraFiles.isEmpty), arguments: cameraFiles) func aCameraRAWFileMakesTheSameJourney(_ file: URL) async throws {
        try await journey(try Data(contentsOf: file))
    }

    private func journey(_ file: Data) async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(file)
        #expect(try Data(contentsOf: library.store.url(for: photo)) == file, "The original is kept byte for byte")

        let unedited = try await library.renderService.export(library.store.url(for: photo), photo.adjustments, format: .jpeg)
        var edit = photo.adjustments
        (edit.exposure, edit.warmth) = (1, 0.4)
        library.store.update(photo.id, adjustments: edit)

        let first = try await library.renderService.export(library.store.url(for: photo), edit, format: .jpeg)
        let (plain, jpeg) = (try Self.decoded(unedited), try Self.decoded(first))
        #expect(jpeg.type == UTType.jpeg.identifier)
        if Self.encodesHEIC {
            let heic = try await library.renderService.export(library.store.url(for: photo), edit, format: .heic)
            #expect(try Self.decoded(heic).type == UTType.heic.identifier)
        }
        let original = try Self.decodedSize(file)
        #expect(Set([jpeg.image.width, jpeg.image.height]) == original, "Exports are full size")
        #expect(try Self.brightness(jpeg.image) > Self.brightness(plain.image) + 5, "A stop of exposure shows in the export")

        let relaunched = library.reopened()
        let saved = try #require(relaunched.photo(photo.id))
        #expect(saved.adjustments == edit)
        let again = try await library.makeRenderService().export(relaunched.url(for: saved), saved.adjustments, format: .jpeg)
        let difference = TestPixels.difference(try TestPixels.redrawn(jpeg.image), try TestPixels.redrawn(try Self.decoded(again).image))
        #expect(difference.max <= 2, "The same edit exports the same picture after a relaunch")
    }

    private nonisolated static func decoded(_ data: Data) throws -> (image: CGImage, type: String?) {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return (try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)), CGImageSourceGetType(source) as String?)
    }

    private static func decodedSize(_ data: Data) throws -> Set<Int> {
        if let raw = CIRAWFilter(imageData: data, identifierHint: nil)?.nativeSize, raw.width > 0 {
            return [Int(raw.width), Int(raw.height)]
        }
        let image = try decoded(data).image
        return [image.width, image.height]
    }

    /// Mean of the color channels, in 8-bit codes.
    private static func brightness(_ image: CGImage) throws -> Double {
        let small = try #require(
            CGContext(
                data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        small.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        let bytes = TestPixels.rgba(try #require(small.makeImage()))
        let colors = bytes.indices.filter { $0 % 4 != 3 }.map { Double(bytes[$0]) }
        return colors.reduce(0, +) / Double(colors.count)
    }
}
