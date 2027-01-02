import EmulsionCore
import Foundation
import ImageIO

@testable import EmulsionKit
@testable import EmulsionLab

enum LabFixtures {
    /// A capture with every field, the second frame of a pair.
    static func capture(pair: UUID? = nil, index: Int = 0, gap: Double? = nil) -> CaptureInfo {
        var info = CaptureInfo(
            format: .proRAW, requestedResolution: .full, flashMode: .off, flashFired: false, rawPixelSize: (8064, 6048), lens: .wide,
            exposure: ExposureMetadata(exposureSeconds: 1.0 / 120, iso: 80, aperture: 1.78, focalLengthMillimetres: 6.86),
            capturedAt: Date(timeIntervalSinceReferenceDate: 800_000_000), deviceModel: "iPhone18,2")
        if let pair { info.pair = CaptureInfo.Pair(id: pair, index: index, count: 2, gapSeconds: gap) }
        return info
    }

    /// Controls in every part of the edit set away from approved.
    static var tunedEdit: LabEdit {
        var edit = LabEdit()
        edit.adjustments.seed = 321
        edit.tuning.halation.returnGainStops = 0.5
        edit.tuning.grain.cellScale = 1.5
        edit.tuning.grain.seedOffset = 3
        edit.adjustments.lightLeak = 0.4
        edit.adjustments.lightLeakVariation = 7
        return edit
    }

    static func files(in folder: URL) -> [URL] {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        return (enumerator?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath }
    }

    /// The Exif user comment of an exported image, if it has one.
    static func exifUserComment(_ data: Data) -> String? {
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        return (properties?[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifUserComment] as? String
    }
}
