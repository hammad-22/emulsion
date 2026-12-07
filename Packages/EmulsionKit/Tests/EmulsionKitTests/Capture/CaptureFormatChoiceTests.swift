import Testing

@testable import EmulsionKit

struct CaptureFormatChoiceTests {
    /// `formats` at 1×; a zoomed stop loses Bayer RAW, as on device (`AVCameraSource`).
    private static func capabilities(_ formats: [RAWFormat], zoomFactor: Double = 1) throws -> CameraCapabilities {
        let available = zoomFactor == 1 ? formats : formats.filter { $0 != .bayer }
        let preferred = try RAWFormat.preferred(
            proRAWAvailable: available.contains(.proRAW), bayerAvailable: available.contains(.bayer))
        return CameraCapabilities(
            lenses: [], lens: .wide, zoomFactor: zoomFactor, rawFormat: preferred, availableRAWFormats: available,
            unzoomedRAWFormats: formats, supportsFullResolution: zoomFactor == 1)
    }

    @Test(arguments: [
        ([RAWFormat.proRAW, .bayer], CaptureFormatChoice.automatic, [RAWFormat.proRAW]),
        ([.proRAW, .bayer], .proRAW, [.proRAW]),
        ([.proRAW, .bayer], .bayer, [.bayer]),
        ([.proRAW, .bayer], .both, [.bayer, .proRAW]),
        ([.bayer], .automatic, [.bayer]),
        ([.bayer], .proRAW, [.bayer]),
        ([.bayer], .both, [.bayer]),
        ([.proRAW], .bayer, [.proRAW]),
        ([.proRAW], .both, [.proRAW]),
    ])
    func choiceResolvesToWhatTheLensOffers(available: [RAWFormat], choice: CaptureFormatChoice, expected: [RAWFormat]) throws {
        #expect(try Self.capabilities(available).formats(for: choice, flashMode: .off) == expected)
    }

    @Test func everyChoiceIsAvailableWhereBothFormatsAre() throws {
        let capabilities = try Self.capabilities([.proRAW, .bayer])
        for choice in CaptureFormatChoice.allCases {
            #expect(capabilities.unavailableReason(for: choice, flashMode: .off) == nil, "\(choice)")
        }
    }

    @Test func aLensWithoutProRAWSaysSo() throws {
        let bayerOnly = try Self.capabilities([.bayer])
        #expect(bayerOnly.unavailableReason(for: .automatic, flashMode: .off) == nil)
        #expect(bayerOnly.unavailableReason(for: .bayer, flashMode: .off) == nil)
        #expect(bayerOnly.unavailableReason(for: .proRAW, flashMode: .off) == "This lens doesn't offer ProRAW.")
    }

    @Test func aLensWithoutRAWSaysSo() throws {
        #expect(try Self.capabilities([.proRAW]).unavailableReason(for: .bayer, flashMode: .off) == "This lens doesn't offer RAW.")
    }

    @Test func bothMissingAtOneTimesNamesTheLens() throws {
        #expect(try Self.capabilities([.bayer]).unavailableReason(for: .both, flashMode: .off) == "Both needs RAW and ProRAW on this lens.")
        #expect(
            try Self.capabilities([.proRAW]).unavailableReason(for: .both, flashMode: .off) == "Both needs RAW and ProRAW on this lens.")
    }

    @Test func zoomedRAWNamesTheZoomWhereTheLensHasItAtOneTimes() throws {
        let zoomed = try Self.capabilities([.proRAW, .bayer], zoomFactor: 2)
        #expect(zoomed.unavailableReason(for: .bayer, flashMode: .off) == "Bayer RAW is available at 1× only.")
        #expect(zoomed.unavailableReason(for: .proRAW, flashMode: .off) == nil)
    }

    @Test func zoomedRAWNamesTheLensWhereItHasNoneAtOneTimes() throws {
        let zoomed = try Self.capabilities([.proRAW], zoomFactor: 2)
        #expect(zoomed.unavailableReason(for: .bayer, flashMode: .off) == "This lens doesn't offer RAW.")
    }

    @Test func zoomedBothNamesTheZoomWhereTheLensHasBothAtOneTimes() throws {
        let zoomed = try Self.capabilities([.proRAW, .bayer], zoomFactor: 2)
        #expect(zoomed.unavailableReason(for: .both, flashMode: .off) == "Both needs Bayer RAW, which is available at 1× only.")
        let proRAWOnly = try Self.capabilities([.proRAW], zoomFactor: 2)
        #expect(proRAWOnly.unavailableReason(for: .both, flashMode: .off) == "Both needs RAW and ProRAW on this lens.")
    }

    @Test func bothIsUnavailableWithTheFlashOnOnly() throws {
        let capabilities = try Self.capabilities([.proRAW, .bayer])
        #expect(capabilities.unavailableReason(for: .both, flashMode: .on) == "Both is unavailable with the flash on.")
        #expect(capabilities.formats(for: .both, flashMode: .on) == [.proRAW])
        #expect(capabilities.formats(for: .both, flashMode: .auto) == [.bayer, .proRAW])
        for choice in CaptureFormatChoice.allCases where choice != .both {
            #expect(capabilities.unavailableReason(for: choice, flashMode: .on) == nil, "\(choice)")
        }
    }

    /// With the flash on, Both names the flash, and in the same sentence anything else it lacks.
    @Test func bothWithTheFlashOnNamesTheFlashAndWhatElseItLacks() throws {
        let zoomed = try Self.capabilities([.proRAW, .bayer], zoomFactor: 2)
        #expect(
            zoomed.unavailableReason(for: .both, flashMode: .on)
                == "Both needs Bayer RAW, which is available at 1× only, and the flash off.")
        #expect(zoomed.unavailableReason(for: .both, flashMode: .auto) == "Both needs Bayer RAW, which is available at 1× only.")
        #expect(
            try Self.capabilities([.proRAW]).unavailableReason(for: .both, flashMode: .on)
                == "Both needs RAW and ProRAW on this lens, and the flash off.")
        #expect(
            try Self.capabilities([.proRAW], zoomFactor: 2).unavailableReason(for: .both, flashMode: .on)
                == "Both needs RAW and ProRAW on this lens, and the flash off.")
    }

    /// The flash never changes the reason for the formats that take one frame.
    @Test func singleFormatReasonsIgnoreTheFlash() throws {
        let zoomed = try Self.capabilities([.proRAW, .bayer], zoomFactor: 2)
        #expect(zoomed.unavailableReason(for: .bayer, flashMode: .on) == "Bayer RAW is available at 1× only.")
        #expect(try Self.capabilities([.bayer]).unavailableReason(for: .proRAW, flashMode: .on) == "This lens doesn't offer ProRAW.")
    }

    @Test func storedValuesStayStable() {
        #expect(CaptureFormatChoice.allCases.map(\.rawValue) == ["automatic", "proRAW", "bayer", "both"])
        #expect(RAWFormat.allCases.map(\.rawValue) == ["proRAW", "bayer"])
        #expect(CameraFlashMode.allCases.map(\.rawValue) == ["off", "on", "auto"])
        #expect(CaptureFormatChoice.allCases.map(\.title) == ["Auto", "ProRAW", "RAW", "Both"])
    }
}
