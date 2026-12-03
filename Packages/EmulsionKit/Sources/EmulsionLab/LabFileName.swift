import Foundation

/// The names the lab build (MOV-179) stores its own files under, in the library folder; the normal app writes none.
/// They are on testers' disks: never rename one.
enum LabFileName {
    static let sidecar = "lab-sidecar.json"
    static let unreadableSidecarPrefix = "lab-sidecar-unreadable-"
    static let measurements = "lab-measurements.jsonl"
}
