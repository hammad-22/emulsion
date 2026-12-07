import Foundation

/// Raw values are stored in `CaptureInfo`; never rename them.
public enum RAWFormat: String, Codable, CaseIterable, Hashable, Sendable {
    /// Demosaiced and multi-frame processed, still scene-referred ("Linear DNG").
    case proRAW = "proRAW"
    case bayer = "bayer"

    public var title: String {
        switch self {
        case .proRAW: String(localized: "ProRAW", bundle: .module, comment: "Apple ProRAW capture format badge")
        case .bayer: String(localized: "RAW", bundle: .module, comment: "Bayer RAW capture format badge")
        }
    }

    static func preferred(proRAWAvailable: Bool, bayerAvailable: Bool) throws(CameraError) -> RAWFormat {
        if proRAWAvailable { return .proRAW }
        if bayerAvailable { return .bayer }
        throw .rawUnsupported
    }
}
