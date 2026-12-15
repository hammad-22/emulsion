import Foundation

public enum MeasureError: LocalizedError, Equatable {
    case missingCommandLineOption(String)
    case unknownOption(String)
    case duplicateOption(String)
    case missingValue(String)
    case invalidNumber(option: String, text: String)
    case invalidFrameWidth(Double)
    case directoryNotFound(String)
    case noImagesFound(String)
    case unreadableImage(String)

    public var errorDescription: String? {
        switch self {
        case .missingCommandLineOption(let option): "Missing required option \(option)."
        case .unknownOption(let option): "Unknown option \(option)."
        case .duplicateOption(let option): "Option \(option) is given more than once."
        case .missingValue(let option): "Option \(option) requires a value."
        case .invalidNumber(let option, let text): "\(option) must be a positive finite number, not \"\(text)\"."
        case .invalidFrameWidth(let width): "Invalid frame width \(width) mm: must be positive and finite."
        case .directoryNotFound(let path): "Directory not found: \(path)."
        case .noImagesFound(let path): "No supported image files found in \(path)."
        case .unreadableImage(let path): "Could not read image at \(path)."
        }
    }
}
