import Foundation

/// The photos that couldn't be imported; the others were.
struct PhotoImportError: LocalizedError {
    struct Failure {
        /// Nil for a photo from Photos, which has no name the user would know.
        let fileName: String?
        let reason: String
    }

    let failures: [Failure]
    let total: Int
    /// More lines wouldn't fit an alert.
    private static let mostLines = 5

    var errorDescription: String? {
        var lines: [String] = []
        for failure in failures {
            let line = failure.fileName.map { "\($0): \(failure.reason)" } ?? failure.reason
            if !lines.contains(line) { lines.append(line) }
        }
        let hidden = lines.count - Self.mostLines
        if hidden > 0 { lines = lines.prefix(Self.mostLines) + [String(localized: "And \(hidden) more.", bundle: .module)] }
        let namesTheOnlyFailure = failures.count == 1 && failures[0].fileName != nil
        if total > 1, !namesTheOnlyFailure {
            lines.insert(String(localized: "\(failures.count) of \(total) photos couldn't be imported.", bundle: .module), at: 0)
        }
        return lines.joined(separator: "\n")
    }
}
