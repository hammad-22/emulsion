import CoreGraphics
import EmulsionCore
import Foundation
import ImageIO
import Testing

@testable import EmulsionKit

/// The preview, the thumbnail, the original in Compare and the export show the same part of the photo (MOV-236).
@MainActor
struct RenderServiceFramingTests {
    /// The middle right of the photo, on its side.
    private static var cropped: Adjustments {
        var a = Adjustments.neutral
        a.framing.turnClockwise()
        a.framing.crop = .init(centerX: 0.5, centerY: 0.7, width: 0.5, height: 0.4)
        return a
    }

    private func add(_ data: Data, to library: TestLibrary) async throws -> URL {
        library.store.url(for: try await library.store.add(data, fileExtension: "jpg"))
    }

    @Test(arguments: [0.0, 4])
    func everyViewOfAPhotoIsFramedAlike(straighten: Double) async throws {
        let library = TestLibrary()
        let url = try await add(TestPhoto.detailedJPEG, to: library)
        let service = library.renderService
        var edit = Self.cropped
        edit.framing.straightenDegrees = straighten

        let export = try TestPixels.decoded(await service.export(url, edit, format: .jpeg))
        let preview = try await service.image(url, edit, maxDimension: 2560)
        let original = try await service.original(url, framing: edit.framing, maxDimension: 2560)
        // The photo is 640 × 480, so 480 × 640 on its side.
        for image in [export, preview, original] {
            #expect(image.width == 240 && image.height == 256)
        }
        #expect(TestPixels.difference(try TestPixels.redrawn(export), try TestPixels.redrawn(preview)).mean < 2)
        // Zero edits reproduce a finished photo, so the original matches too, but only where it is framed the same.
        #expect(TestPixels.difference(try TestPixels.redrawn(original), try TestPixels.redrawn(preview)).mean < 3)
    }

    /// A cropped photo is developed larger, so its crop fills the size asked for.
    @Test func aCropIsAsSharpAsTheWholePhoto() async throws {
        let library = TestLibrary()
        let url = try await add(TestPhoto.large, to: library)
        let service = library.renderService
        var edit = Adjustments.neutral
        edit.framing.crop = .init(width: 0.25, height: 0.25)

        let thumbnail = try await service.image(url, edit, maxDimension: 256)
        #expect(thumbnail.width == 256 && thumbnail.height == 192)
        #expect(service.cachedThumbnail(url, edit, maxDimension: 256) === thumbnail)
        #expect(service.cachedThumbnail(url, .neutral, maxDimension: 256) == nil, "the whole photo is another thumbnail")
        let original = try await service.original(url, framing: edit.framing, maxDimension: 256)
        #expect(original.width == 256 && original.height == 192)

        let editor = try await service.image(url, edit, maxDimension: 2560)
        #expect(editor.width == Int(RenderService.maxPreviewDimension) / 4, "the develop stays within its cap")
    }

    private func jpeg(_ image: CGImage, properties: CFDictionary? = nil) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, properties)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// Panorama, 3:2 and 4:3. Lanczos rounds a fractional short edge up to the next pixel (MOV-241).
    @Test(arguments: [(56, 35), (280, 171), (315, 192)], [false, true])
    func opaqueThumbnailsStayOpaqueToEveryEdge(edges: (source: Int, thumbnail: Int), portrait: Bool) async throws {
        let longEdge = 420
        let bounds = CGRect(x: 0, y: 0, width: portrait ? edges.source : longEdge, height: portrait ? longEdge : edges.source)
        let photo = try #require(TestPixels.decoded(TestPhoto.detailedJPEG).cropping(to: bounds))
        let library = TestLibrary()
        let url = try await add(jpeg(photo), to: library)
        let image = try await library.renderService.image(url, .init(), maxDimension: 256)
        #expect(image.width == (portrait ? edges.thumbnail : 256))
        #expect(image.height == (portrait ? 256 : edges.thumbnail))
        let rgba = TestPixels.rgba(try TestPixels.redrawn(image))
        let minimumAlpha = stride(from: 3, to: rgba.count, by: 4).lazy.map { rgba[$0] }.min()
        #expect(minimumAlpha == 255)
    }

    /// Grid cells of 257…512 px share one cached thumbnail, so the first to ask must not decide its sharpness.
    @Test func cellsThatShareAThumbnailRenderItAlike() async throws {
        let library = TestLibrary()
        let url = try await add(TestPhoto.large, to: library)
        var edit = Adjustments.neutral
        edit.framing.crop = .init(width: 0.5, height: 0.5)
        let small = try await library.renderService.image(url, edit, maxDimension: 260)
        #expect(small.width == 512)
        #expect(library.renderService.cachedThumbnail(url, edit, maxDimension: 512) === small)
    }

    /// A photo stored on its side (EXIF orientation 6) is measured upright.
    @Test func aSidewaysPhotoIsMeasuredUpright() async throws {
        let data = try jpeg(TestPixels.decoded(TestPhoto.detailedJPEG), properties: [kCGImagePropertyOrientation: 6] as CFDictionary)
        let library = TestLibrary()
        let url = try await add(data, to: library)
        var framing = Framing()
        framing.crop = .init(width: 1, height: 0.25)
        // 480 × 640 upright, cropped to 480 × 160: the long edge goes from 640 to 480.
        let developed = library.renderService.frameDimension(for: 512, of: url, framing)
        #expect(abs(developed - 512 * 640 / 480) < 0.01)
        #expect(library.renderService.frameDimension(for: 300, of: url, Framing()) == 300)
    }

    @Test func aRenderFramedAnotherWayNeverStandsIn() async throws {
        let library = TestLibrary()
        let url = try await add(TestPhoto.jpeg, to: library)
        let service = library.renderService
        let whole = try await service.image(url, .neutral, maxDimension: 900)
        #expect(service.latestRender(url, .neutral, tuning: .approved) === whole)
        #expect(service.latestRender(url, Self.cropped, tuning: .approved) == nil)
        let cropped = try await service.image(url, Self.cropped, maxDimension: 900)
        #expect(service.latestRender(url, Self.cropped, tuning: .approved) === cropped)
        #expect(service.latestRender(url) == nil)
    }

    /// Reset, looks and stamping: the crop is the photo's own, and one edit like any other.
    @Test func aCropBelongsToItsPhoto() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let session = EditSession(photo: photo, store: library.store)
        #expect(!session.isEdited)
        session.adjustments.framing = Self.cropped.framing
        #expect(session.isEdited)

        session.apply(try TestLooks.curated(1))
        #expect(session.adjustments.framing == Self.cropped.framing)
        session.stamp(try TestLooks.curated(4), groups: [.film, .texture, .light, .color])
        session.stamp(try TestLooks.curated(2), groups: [.film])
        #expect(session.adjustments.framing == Self.cropped.framing)
        session.save()
        #expect(library.reopened().photo(photo.id)?.adjustments.framing == Self.cropped.framing)

        session.reset()
        #expect(session.adjustments.framing == Framing() && !session.isEdited)
    }
}
