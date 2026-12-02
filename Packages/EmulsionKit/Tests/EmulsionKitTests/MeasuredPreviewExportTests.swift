import CoreGraphics
import EmulsionCore
import Foundation
import ImageIO
import Testing

@testable import EmulsionKit

/// Does a measured highlight energy map (MOV-158) remove the editor's and the export's disagreement about the glow at a
/// white balance other than as shot (MOV-190)? The night lamps captured with two dark frames, as a linear RAW, rendered
/// at the editor's size (with the full-size develop's clipped light, as the editor does) and exported then scaled to
/// the same size, with the clipped-highlight estimate alone and with the stored map. On this scene the map does not fix
/// a white balance gap (the estimate shows none here) and adds its own preview-size gap (see the numbers below).
@MainActor @Suite(.serialized, .timeLimit(.minutes(10)))
struct MeasuredPreviewExportTests {
    /// Half the capture's 512 px long edge, so the preview is a resized develop, as in the editor.
    private static let editorSize: CGFloat = 256
    /// Red excess below this is JPEG coding, not glow (8-bit codes).
    private static let jpegNoiseCodes = 3.0

    struct Glow {
        /// Σ of the positive change in every channel (8-bit codes), render less the same render at halation 0.
        let total: Double
        /// Σ of the red excess over the mean of green and blue, above JPEG noise (the rim's color).
        let redExcess: Double
    }

    @Test(arguments: [false, true])
    func previewAndExportGlow(measured: Bool) async throws {
        var lines = ["MOV-190 preview vs export glow, night lamps, \(measured ? "measured map" : "estimate only")"]
        for warm in [false, true] {
            let library = TestLibrary()
            let url = library.store.url(for: try await library.captureWithDarkFrames())
            library.settings.rendersMeasuredHighlights = measured
            let service = library.renderService
            var look = Adjustments.clippedHighlightEstimate
            look.grain = 0
            look.whiteBalance = warm ? CameraWhiteBalance(temperature: 3000, tint: 0) : try Self.asShot(url)
            var plain = look
            plain.halation = 0

            service.open(url)
            await (try await service.refinableImage(url, look, maxDimension: Self.editorSize)).refinement?.value
            let editor = try await service.refinableImage(url, look, maxDimension: Self.editorSize)
            #expect(editor.refinement == nil, "rendered with the measured clipped light")
            let editorGlow = try Self.glow(await service.image(url, plain, maxDimension: Self.editorSize), editor.image)
            let size = (editor.image.width, editor.image.height)
            #expect(CGFloat(max(size.0, size.1)) == Self.editorSize)
            let exportGlow = try Self.glow(
                await Self.exported(service, url, plain, size: size), await Self.exported(service, url, look, size: size))
            await service.close(url).value

            let totalGap = (editorGlow.total - exportGlow.total) / exportGlow.total
            let rimGap = (editorGlow.redExcess - exportGlow.redExcess) / exportGlow.redExcess
            lines.append(
                String(
                    format: "  %@: glow editor %.0f export %.0f (%+.1f%%); rim red excess editor %.0f export %.0f (%+.1f%%)",
                    warm ? "3000 K" : "as shot", editorGlow.total, exportGlow.total, 100 * totalGap, editorGlow.redExcess,
                    exportGlow.redExcess, 100 * rimGap))
            #expect(editorGlow.total > 0 && exportGlow.total > 0)
            // Measured: the estimate's rim agrees within 5% at both white balances here (−3.2%, −3.1%; the total is
            // about 10% under even with the editor at full size, JPEG and render intent). With the map the 256 px
            // editor has 48–61% less rim than the export (−47.5% as shot, −60.7% at 3000 K, where the map carried to
            // the white balance now gives the lamps less red and the glow is weaker; −46.5% and −42.5% with version-1
            // maps), while at full size it agreed (+3.7%, +2.2%, version 1): not MOV-190's white balance gap. At a
            // 1024 px editor size the gap is 17–19% (`MeasuredWhiteBalanceTests.editorPreviewAddsTheExportsLight`). The preview adds the full size's light
            // and glow (`MeasuredPreviewConservationTests`, within 0.1%); the rim is lost in the print, on dark ground
            // beside the lamps, and more so as the glow weakens (unverified cause: the print's toe over the glow's
            // steep fall-off, averaged before the print in a preview and after it in the export). Printed, not asserted.
            // This red sum is not a rim measure at this size: per lamp, peak and integral (`MeasuredWhiteBalanceTests.
            // editorPreviewAddsTheExportsLight`) show the 256 px preview's rim 1% weaker to 47% stronger than the export,
            // where a pixel (0.14 mm) is twice the rim's half-width.
            if !measured { #expect(abs(rimGap) < 0.05, "editor \(editorGlow.redExcess), export \(exportGlow.redExcess)") }
        }
        print(lines.joined(separator: "\n"))
    }

    /// The RAW's own as-shot white balance, as `Developer` reads it.
    private static func asShot(_ url: URL) throws -> CameraWhiteBalance {
        let renderer = try #require(TestLibrary.renderer)
        let negative = try renderer.developer.develop(Data(contentsOf: url), maxDimension: 64, whiteBalance: nil, exposureAnchorStops: nil)
        return try #require(negative.asShotWhiteBalance)
    }

    private static func glow(_ without: CGImage, _ with: CGImage) throws -> Glow {
        let (a, b) = (TestPixels.rgba(try TestPixels.redrawn(without)), TestPixels.rgba(try TestPixels.redrawn(with)))
        #expect(a.count == b.count)
        var (total, red) = (0.0, 0.0)
        for i in stride(from: 0, to: min(a.count, b.count), by: 4) {
            let change = (0..<3).map { Double(b[i + $0]) - Double(a[i + $0]) }
            total += change.reduce(0) { $0 + max($1, 0) }
            let excess = change[0] - (change[1] + change[2]) / 2
            if excess > jpegNoiseCodes { red += excess }
        }
        return Glow(total: total, redExcess: red)
    }

    /// The JPEG export, scaled to `size` (high-quality interpolation) in Display P3.
    private static func exported(_ service: RenderService, _ url: URL, _ adjustments: Adjustments, size: (Int, Int)) async throws
        -> CGImage
    {
        let data = try await service.export(url, adjustments, format: .jpeg)
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let image = try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let context = try #require(
            CGContext(
                data: nil, width: size.0, height: size.1, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: size.0, height: size.1))
        return try #require(context.makeImage())
    }
}
