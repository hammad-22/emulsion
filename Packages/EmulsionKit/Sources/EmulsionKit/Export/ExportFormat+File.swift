import EmulsionCore
import Foundation
import UniformTypeIdentifiers

extension Renderer.ExportFormat {
    public var title: String {
        switch self {
        case .heic: String(localized: "HEIC", bundle: .module, comment: "Export file format")
        case .jpeg: String(localized: "JPEG", bundle: .module, comment: "Export file format")
        }
    }

    var contentType: UTType {
        switch self {
        case .heic: .heic
        case .jpeg: .jpeg
        }
    }
}
