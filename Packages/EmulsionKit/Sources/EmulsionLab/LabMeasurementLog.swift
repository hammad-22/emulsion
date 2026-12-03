import EmulsionKit
import Foundation

/// The lab's measurements as JSON lines (MOV-179), one per measurement, in the library folder, to share as a file.
/// Bounded: past `maximumLines` the oldest go, down to `keptShare` of it, so a full log isn't rewritten on every
/// append. No personal data: the device model, OS version and thermal state, the sizes and values measured, and the
/// tuning that differed from approved.
public actor LabMeasurementLog {
    public struct Entry: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case preview, export
        }

        public var date: Date
        public var kind: Kind
        public var deviceModel: String
        public var osVersion: String
        public var thermalState: String
        public var pixelWidth: Int?
        public var pixelHeight: Int?
        public var format: String?
        /// Named with their unit: "durationMilliseconds", "peakBytes".
        public var values: [String: Double]
        /// `LabReadout.changedTuning`: empty at approved.
        public var tuning: [String]

        public init(
            kind: Kind, pixelWidth: Int? = nil, pixelHeight: Int? = nil, format: String? = nil, values: [String: Double],
            tuning: [String], date: Date = .now, thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
        ) {
            self.date = date
            self.kind = kind
            deviceModel = DeviceModel.identifier
            osVersion = ProcessInfo.processInfo.operatingSystemVersionString
            self.thermalState = thermalState.labName
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.format = format
            self.values = values
            self.tuning = tuning
        }
    }

    /// About a year of a measurement every few minutes, a few MB.
    public static let maximumLines = 5_000

    /// The share of `maximumLines` a trim keeps.
    static let keptShare = 0.8

    public nonisolated let fileURL: URL
    private let maximumLines: Int
    /// Lines in the file, counted on the first append.
    private var lineCount: Int?

    /// The log of `library`'s folder.
    public init(library: PhotoStore) {
        self.init(folder: library.folder)
    }

    init(folder: URL, maximumLines: Int = LabMeasurementLog.maximumLines) {
        fileURL = folder.appending(path: LabFileName.measurements)
        self.maximumLines = maximumLines
    }

    public func append(_ entry: Entry) throws {
        var line = try LabCoding.encoder.encode(entry)
        line.append(0x0A)
        var lines = lineCount ?? readLines().count
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: fileURL, options: .atomic)
            lines = 0
        }
        lines += 1
        if lines > maximumLines {
            let kept = readLines().suffix(max(1, Int(Double(maximumLines) * Self.keptShare)))
            try Data((kept.joined(separator: "\n") + "\n").utf8).write(to: fileURL, options: .atomic)
            lines = kept.count
        }
        lineCount = lines
    }

    /// Every readable entry, oldest first; a line that doesn't decode is skipped.
    public func entries() -> [Entry] {
        readLines().compactMap { try? LabCoding.decoder.decode(Entry.self, from: Data($0.utf8)) }
    }

    public func clear() throws {
        do { try FileManager.default.removeItem(at: fileURL) } catch CocoaError.fileNoSuchFile {}
        lineCount = 0
    }

    private func readLines() -> [String] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }
}

extension ProcessInfo.ThermalState {
    /// "nominal", "fair", "serious" or "critical".
    var labName: String {
        switch self {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}
