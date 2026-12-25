import CoreGraphics
import Testing

@testable import EmulsionUI

struct RenderedPhotoTests {
    private static func pixel() throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(context.makeImage())
    }

    @Test func aStandInShowsUntilTheFirstRender() throws {
        let latest = try Self.pixel()
        #expect(RenderedPhoto.shownImage(rendered: nil, thumbnail: nil, latestEdit: latest, failed: false) === latest)
    }

    @Test func aFailedRenderIsNotHiddenByAStandIn() throws {
        let latest = try Self.pixel()
        #expect(RenderedPhoto.shownImage(rendered: nil, thumbnail: nil, latestEdit: latest, failed: true) == nil)
    }

    @Test func anExactThumbnailStillShowsAfterAFailure() throws {
        let thumbnail = try Self.pixel()
        #expect(RenderedPhoto.shownImage(rendered: nil, thumbnail: thumbnail, latestEdit: nil, failed: true) === thumbnail)
    }
}

extension RenderedPhotoTests {
    @MainActor @Test func previewAndHistogramAdvanceTogetherIncludingRefinement() async throws {
        let scope = PreviewScope()
        let first = scope.begin()
        let second = scope.begin()
        let older = try Self.pixel()
        let newer = try Self.pixel()
        let refinement = try Self.pixel()
        #expect(await scope.present(older, ticket: first))
        #expect(scope.image === older)
        #expect(scope.histogram != nil)
        #expect(await scope.present(newer, ticket: second))
        #expect(await scope.present(refinement, ticket: second))
        #expect(await !scope.present(older, ticket: first))
        #expect(scope.image === refinement)
    }
}
