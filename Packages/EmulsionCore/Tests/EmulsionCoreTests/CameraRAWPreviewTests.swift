import CoreGraphics
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// Camera RAW files that aren't DNGs and that Apple's decoder can't read (MOV-223): never opened as their small preview.
/// Synthetic layouts only; no real camera file was available.
struct CameraRAWPreviewTests {
    static var developer: Developer { EmulsionTestCase.sharedRenderer.developer }

    @Test(arguments: SyntheticCameraRAW.Layout.allCases, SyntheticCameraRAW.ByteOrder.allCases)
    func anUnreadableCameraRAWIsNotOpenedAsItsPreview(_ layout: SyntheticCameraRAW.Layout, _ order: SyntheticCameraRAW.ByteOrder) {
        let file = SyntheticCameraRAW(byteOrder: order, layout: layout).data()
        #expect(Developer.isUnreadableCameraRAW(file))
        #expect(throws: EmulsionError.unreadableCameraRAW) { try Self.developer.develop(file) }
        #expect(throws: EmulsionError.unreadableCameraRAW) { try Self.developer.develop(file, maxDimension: 64) }
    }

    /// ImageIO types this one as RAW by its signature, unlike the others.
    @Test func aRAWTypedFileTheDecoderCannotReadIsUnreadable() {
        let file = SyntheticCameraRAW(byteOrder: .littleEndian, layout: .nextDirectory, hasCR2Signature: true).data()
        #expect(Developer.isRAW(file))
        #expect(Developer.isUnreadableCameraRAW(file))
    }

    @Test(arguments: SyntheticCameraRAW.Layout.allCases, SyntheticCameraRAW.ByteOrder.allCases)
    func aTIFFWithMorePicturesStillOpens(_ layout: SyntheticCameraRAW.Layout, _ order: SyntheticCameraRAW.ByteOrder) throws {
        let file = SyntheticCameraRAW(byteOrder: order, layout: layout, content: .picture).data()
        #expect(!Developer.isUnreadableCameraRAW(file))
        let developed = try Self.developer.develop(file)
        #expect(developed.contract == .displayReferred)
        #expect(developed.size == CGSize(width: SyntheticCameraRAW.previewSize.width, height: SyntheticCameraRAW.previewSize.height))
    }

    @Test(arguments: SyntheticDNG.Mosaic.allCases) func aDNGIsReadable(_ mosaic: SyntheticDNG.Mosaic) {
        #expect(!Developer.isUnreadableCameraRAW(RAWDevelopChart.dng(mosaic, chart: RAWDevelopTests.chart)))
    }

    @Test func damagedDirectoriesEndTheSearch() {
        let file = SyntheticCameraRAW(layout: .nextDirectory, content: .picture).data()
        for length in [0, 3, 8, 17, 40, 600] { #expect(!TIFFSensorData.isPresent(in: file.prefix(length))) }

        let loop = Data("II".utf8) + Data([42, 0, 8, 0, 0, 0, 0, 0, 8, 0, 0, 0])
        #expect(!TIFFSensorData.isPresent(in: loop))
        let outside = Data("II".utf8) + Data([42, 0, 255, 255, 255, 255])
        #expect(!TIFFSensorData.isPresent(in: outside))
    }

    @Test func aSliceIsReadFromItsOwnStart() {
        let file = Data([1, 2, 3]) + SyntheticCameraRAW().data()
        #expect(TIFFSensorData.isPresent(in: file.dropFirst(3)))
    }
}
