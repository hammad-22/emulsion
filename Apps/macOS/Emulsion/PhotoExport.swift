import EmulsionCore
import EmulsionKit
import UniformTypeIdentifiers

/// What the Export menu can write for the open photo.
enum PhotoExport {
    case jpeg, heic, negative, printLUT

    var contentType: UTType {
        switch self {
        case .jpeg: .jpeg
        case .heic: .heic
        case .negative: UTType(filenameExtension: "dpx") ?? .data
        case .printLUT: UTType(filenameExtension: "cube") ?? .data
        }
    }

    /// Told in the save panel, because the file alone doesn't look like the edit.
    var note: String? {
        switch self {
        case .jpeg, .heic: nil
        case .negative:
            String(localized: "A Cineon log negative. Apply the print LUT to it. Highlights, Shadows and Grain aren’t included.")
        case .printLUT:
            String(localized: "The print for the negative DPX, in Display P3. Highlights, Shadows and Grain aren’t included.")
        }
    }

    func data(of url: URL, _ adjustments: Adjustments, from renderer: RenderService) async throws -> Data {
        switch self {
        case .jpeg: try await renderer.export(url, adjustments, format: .jpeg)
        case .heic: try await renderer.export(url, adjustments, format: .heic)
        case .negative: try await renderer.negativeDPX(url, adjustments)
        case .printLUT: try await renderer.printLUT(adjustments)
        }
    }
}

extension EditSession {
    /// Only RAW photos, which have an as-shot white balance, with a film look have a negative.
    var hasNegative: Bool { asShotWhiteBalance != nil && adjustments.process == .film }
}
