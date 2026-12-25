import Foundation

/// A RAW photo's exposure anchor (MOV-134, MOV-141). See Packages/EmulsionKit/NOTES.md, "PhotoRecord and StoredExposureAnchor".
struct StoredExposureAnchor: Codable, Equatable, Sendable {
    let stops: Double
    /// The file it was measured from; its coding keys are part of the library index.
    let source: FileIdentity
    /// Missing on anchors saved before a failed measurement was an error (MOV-224): it was saved as 0.
    var failuresAreErrors: Bool? = true

    /// A 0 that may be a failed measurement is measured once more.
    var isReliable: Bool { stops != 0 || failuresAreErrors == true }
}
