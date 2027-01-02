#if os(iOS)
    import CoreGraphics
    import Testing
    import UIKit

    @testable import EmulsionUI

    @MainActor
    struct PhotoScrollViewTests {
        private func image(_ width: Int, _ height: Int) throws -> CGImage {
            let context = try #require(
                CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            return try #require(context.makeImage())
        }

        /// A crop or a quarter turn changes the photo's shape while it is on screen (MOV-236).
        @Test func aPhotoOfANewShapeFillsTheView() throws {
            let view = PhotoScrollView()
            view.frame = CGRect(x: 0, y: 0, width: 400, height: 700)
            view.show(try image(800, 600))
            view.layoutIfNeeded()
            #expect(view.contentSize == CGSize(width: 400, height: 300))
            view.show(try image(600, 800))
            view.layoutIfNeeded()
            #expect(abs(view.contentSize.width - 400) < 0.01 && abs(view.contentSize.height - 400 / 0.75) < 0.01)
        }

        @Test func aSharperRenderOfTheSamePhotoKeepsTheLayout() throws {
            let view = PhotoScrollView()
            view.frame = CGRect(x: 0, y: 0, width: 400, height: 700)
            view.show(try image(800, 600))
            view.layoutIfNeeded()
            view.show(try image(1601, 1200))
            view.layoutIfNeeded()
            #expect(view.contentSize == CGSize(width: 400, height: 300))
        }
    }
#endif
