import EmulsionKit
import SwiftUI

enum ExportResult: Equatable {
    case saved
    case failed(String, isAccessDenied: Bool)

    init(_ error: any Error) {
        self = .failed(error.localizedDescription, isAccessDenied: error.isPhotosAccessDenied)
    }

    var message: String {
        switch self {
        case .saved: String(localized: "Saved to Photos")
        case .failed(let message, _): message
        }
    }

    var isAccessDenied: Bool {
        if case .failed(_, isAccessDenied: true) = self { true } else { false }
    }

    var feedback: SensoryFeedback {
        switch self {
        case .saved: .success
        case .failed: .error
        }
    }
}
