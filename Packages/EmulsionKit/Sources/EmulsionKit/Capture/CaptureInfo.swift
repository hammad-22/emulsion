import Foundation

/// How one photo was captured, as the camera delivered it. No location or other personal data.
/// See Packages/EmulsionKit/NOTES.md, "CaptureInfo".
public struct CaptureInfo: Codable, Hashable, Sendable {
    /// One frame of a shutter press that captured several formats back to back.
    public struct Pair: Codable, Hashable, Sendable {
        public let id: UUID
        /// 0 is the frame taken first.
        public let index: Int
        public let count: Int
        /// From the pair's first frame to this one, by the camera's clock; nil for the first.
        public let gapSeconds: Double?
    }

    public let format: RAWFormat
    /// What was asked of the camera, after falling back to 12 MP where the lens lacks 48 MP, when zoomed or with the
    /// flash on.
    public let requestedResolution: AppSettings.Resolution
    /// The flash mode this frame was captured with; nil in records from before flash support.
    public let flashMode: CameraFlashMode?
    /// Whether the flash fired for this frame (`AVCaptureResolvedPhotoSettings.isFlashEnabled`); nil in records from
    /// before it was recorded.
    public let flashFired: Bool?
    /// As delivered; nil where the camera didn't say.
    public let rawPixelWidth: Int?
    public let rawPixelHeight: Int?
    public let lens: CameraLens
    /// The hardware identifier, such as "iPhone18,2".
    public let deviceModel: String
    public let exposureSeconds: Double?
    public let iso: Double?
    public let aperture: Double?
    public let focalLengthMillimetres: Double?
    public let capturedAt: Date
    public internal(set) var pair: Pair?

    init(
        format: RAWFormat, requestedResolution: AppSettings.Resolution, flashMode: CameraFlashMode, flashFired: Bool,
        rawPixelSize: (width: Int, height: Int)?, lens: CameraLens,
        exposure: ExposureMetadata, capturedAt: Date, deviceModel: String = DeviceModel.identifier
    ) {
        self.format = format
        self.requestedResolution = requestedResolution
        self.flashMode = flashMode
        self.flashFired = flashFired
        rawPixelWidth = rawPixelSize?.width
        rawPixelHeight = rawPixelSize?.height
        self.lens = lens
        self.deviceModel = deviceModel
        exposureSeconds = exposure.exposureSeconds
        iso = exposure.iso
        aperture = exposure.aperture
        focalLengthMillimetres = exposure.focalLengthMillimetres
        self.capturedAt = capturedAt
    }

    public var megapixels: Double? {
        guard let rawPixelWidth, let rawPixelHeight else { return nil }
        return Double(rawPixelWidth * rawPixelHeight) / 1_000_000
    }

    /// For example "RAW · 12 MP · 1/120 s · ISO 80 · ƒ/1.8"; what the camera didn't report is left out.
    public var summary: String { summary(locale: .autoupdatingCurrent) }

    func summary(locale: Locale) -> String {
        let whole = Self.number(locale).precision(.fractionLength(0))
        let tenths = Self.number(locale).precision(.fractionLength(0...1))
        var parts = [format.title]
        // Rounded down, as cameras name their sizes (48 MP for 48.8 million pixels).
        if let megapixels {
            let size = megapixels.rounded(.down).formatted(whole)
            parts.append(String(localized: "\(size) MP", bundle: .module, comment: "Photo size in megapixels"))
        }
        if let exposureSeconds, exposureSeconds > 0 {
            parts.append(Self.shutterSpeed(exposureSeconds, locale: locale))
        }
        if let iso {
            parts.append(String(localized: "ISO \(iso.formatted(whole))", bundle: .module, comment: "Sensor sensitivity"))
        }
        if let aperture {
            parts.append(String(localized: "ƒ/\(aperture.formatted(tenths))", bundle: .module, comment: "Aperture as an f-number"))
        }
        return parts.joined(separator: " · ")
    }

    /// Fractions of a second as photographers write them (1/120 s); a second or longer as a number.
    package static func shutterSpeed(_ seconds: Double, locale: Locale) -> String {
        guard seconds < 1 else {
            let tenths = number(locale).precision(.fractionLength(0...1))
            return String(localized: "\(seconds.formatted(tenths)) s", bundle: .module, comment: "Shutter speed in seconds")
        }
        let denominator = (1 / seconds).rounded().formatted(number(locale).precision(.fractionLength(0)))
        return String(localized: "1/\(denominator) s", bundle: .module, comment: "Shutter speed as a fraction of a second")
    }

    private static func number(_ locale: Locale) -> FloatingPointFormatStyle<Double> {
        FloatingPointFormatStyle<Double>.number.grouping(.never).locale(locale)
    }
}
