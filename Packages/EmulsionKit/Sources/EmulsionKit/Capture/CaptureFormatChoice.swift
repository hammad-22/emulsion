import Foundation

/// The RAW format a shutter press asks for. Raw values are stored in `AppSettings`; never rename them.
public enum CaptureFormatChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    /// ProRAW where the lens offers it, else Bayer RAW.
    case automatic = "automatic"
    case proRAW = "proRAW"
    case bayer = "bayer"
    /// The same scene in Bayer RAW, then ProRAW, back to back.
    case both = "both"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: String(localized: "Auto", bundle: .module, comment: "Capture format choice: the camera picks")
        case .proRAW: RAWFormat.proRAW.title
        case .bayer: RAWFormat.bayer.title
        case .both: String(localized: "Both", bundle: .module, comment: "Capture format choice: RAW then ProRAW")
        }
    }

    /// The formats this choice captures, in order, where the lens offers them all; `automatic` is the lens's own.
    func requiredFormats(automatic: RAWFormat) -> [RAWFormat] {
        switch self {
        case .automatic: [automatic]
        case .proRAW: [.proRAW]
        case .bayer: [.bayer]
        // Bayer first: it is the speed-prioritized frame.
        case .both: [.bayer, .proRAW]
        }
    }
}
