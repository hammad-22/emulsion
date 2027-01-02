import Foundation

public struct CameraCapabilities: Sendable, Equatable {
    public let lenses: [LensOption]
    public let lens: CameraLens
    public let zoomFactor: Double
    /// The active camera; nil only when a source doesn't say.
    public let camera: CameraIdentity?
    /// What a camera switch chooses from, best first; one stands for all the rear lenses.
    let cameras: [CameraIdentity]
    /// What `CaptureFormatChoice.automatic` captures.
    public let rawFormat: RAWFormat
    /// What the active lens offers, discovered at run time.
    public let availableRAWFormats: [RAWFormat]
    /// What the active lens offers at 1×, where Bayer RAW is not cropped away; tells a zoomed stop from a lens without it.
    let unzoomedRAWFormats: [RAWFormat]
    public let flashModes: [CameraFlashMode]
    public let exposure: CameraExposure?
    /// 48 MP as well as 12 MP.
    public let supportsFullResolution: Bool
    /// Read when the camera started or switched lens; `CameraModel.darkFrameCapabilities()` reads them again.
    public let darkFrames: DarkFrameCapabilities?

    init(
        lenses: [LensOption], lens: CameraLens, zoomFactor: Double = 1, rawFormat: RAWFormat, availableRAWFormats: [RAWFormat],
        unzoomedRAWFormats: [RAWFormat]? = nil, supportsFullResolution: Bool, exposure: CameraExposure? = nil,
        flashModes: [CameraFlashMode] = [.off], darkFrames: DarkFrameCapabilities? = nil,
        camera: CameraIdentity? = nil, cameras: [CameraIdentity] = []
    ) {
        self.lenses = lenses
        self.lens = lens
        self.zoomFactor = zoomFactor
        self.rawFormat = rawFormat
        self.availableRAWFormats = availableRAWFormats
        self.unzoomedRAWFormats = unzoomedRAWFormats ?? availableRAWFormats
        self.exposure = exposure
        self.flashModes = flashModes
        self.supportsFullResolution = supportsFullResolution
        self.darkFrames = darkFrames
        self.camera = camera
        self.cameras = cameras
    }

    /// The zoom stop in use.
    public var selectedLens: LensOption? { lenses.first { $0.lens == lens && $0.zoomFactor == zoomFactor } }

    public func resolution(for requested: AppSettings.Resolution, flashMode: CameraFlashMode = .off) -> AppSettings.Resolution {
        supportsFullResolution && flashMode != .on ? requested : .standard
    }

    /// The frames one shutter press captures, in order; a choice this lens lacks, or Both with the flash on, falls back to
    /// what it offers.
    public func formats(for choice: CaptureFormatChoice, flashMode: CameraFlashMode) -> [RAWFormat] {
        isAvailable(choice, flashMode: flashMode) ? choice.requiredFormats(automatic: rawFormat) : [rawFormat]
    }

    /// Why this lens can't capture `choice`, for a disabled control; nil when it can. Both with the flash on names the
    /// flash, with what else it lacks; a format missing only while zoomed names the zoom.
    public func unavailableReason(for choice: CaptureFormatChoice, flashMode: CameraFlashMode) -> String? {
        guard !isAvailable(choice, flashMode: flashMode) else { return nil }
        switch choice {
        case .automatic: return nil
        case .proRAW: return String(localized: "This lens doesn't offer ProRAW.", bundle: .module)
        case .bayer where missingOnlyWhileZoomed(choice):
            return String(localized: "Bayer RAW is available at 1× only.", bundle: .module)
        case .bayer: return String(localized: "This lens doesn't offer RAW.", bundle: .module)
        case .both:
            let flashOn = flashMode == .on
            if offersEveryFormat(choice) { return String(localized: "Both is unavailable with the flash on.", bundle: .module) }
            if missingOnlyWhileZoomed(choice) {
                return flashOn
                    ? String(localized: "Both needs Bayer RAW, which is available at 1× only, and the flash off.", bundle: .module)
                    : String(localized: "Both needs Bayer RAW, which is available at 1× only.", bundle: .module)
            }
            return flashOn
                ? String(localized: "Both needs RAW and ProRAW on this lens, and the flash off.", bundle: .module)
                : String(localized: "Both needs RAW and ProRAW on this lens.", bundle: .module)
        }
    }

    /// Whether `choice` lacks a format only because the stop is zoomed: the camera offers Bayer RAW only at 1×
    /// (`AVCameraSource`), and this lens offers every format `choice` needs there.
    private func missingOnlyWhileZoomed(_ choice: CaptureFormatChoice) -> Bool {
        zoomFactor != 1 && choice.requiredFormats(automatic: rawFormat).allSatisfy(unzoomedRAWFormats.contains)
    }

    /// Whether this lens offers every format `choice` needs. Both is off while the flash is on: a second flash a moment
    /// later lights a different scene.
    func isAvailable(_ choice: CaptureFormatChoice, flashMode: CameraFlashMode) -> Bool {
        offersEveryFormat(choice) && !(choice == .both && flashMode == .on)
    }

    private func offersEveryFormat(_ choice: CaptureFormatChoice) -> Bool {
        choice.requiredFormats(automatic: rawFormat).allSatisfy(availableRAWFormats.contains)
    }
}
