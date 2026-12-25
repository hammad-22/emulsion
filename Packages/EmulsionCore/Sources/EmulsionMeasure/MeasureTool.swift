import Foundation

/// CLI driver for `emulsion-measure` (MOV-175).
public enum MeasureTool {
    public static let supportedExtensions: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "heic", "heif"]
    static let usageExitCode: Int32 = 64
    static let failureExitCode: Int32 = 1

    public static func main(arguments: [String]) -> Int32 {
        let command: MeasureCommand
        do {
            command = try MeasureCommand(arguments: arguments)
        } catch {
            try? FileHandle.standardError.write(contentsOf: Data("\(error.localizedDescription)\n\n\(MeasureCommand.usage)\n".utf8))
            return usageExitCode
        }
        do {
            let output = try perform(command)
            print(output, terminator: "")
            return 0
        } catch {
            try? FileHandle.standardError.write(contentsOf: Data("\(error.localizedDescription)\n".utf8))
            return failureExitCode
        }
    }

    public static func perform(_ command: MeasureCommand) throws -> String {
        switch command {
        case .help:
            return MeasureCommand.usage + "\n"
        case .compare(let referenceDir, let renderDir, let outDir, let frameWidth):
            let referenceURLs = try images(in: referenceDir)
            let renderURLs = try images(in: renderDir)
            let longEdges = try (referenceURLs + renderURLs).map(MeasuredFrame.longEdge(of:))
            let settings = ScanGapReport.Settings(frameWidthMillimetres: frameWidth, longEdges: longEdges)
            let refReports = try measure(referenceURLs, settings: settings)
            let renReports = try measure(renderURLs, settings: settings)
            let report = ScanGapReport.compare(referenceReports: refReports, renderReports: renReports, settings: settings)
            let markdown = report.markdownSummary()
            guard let outDir else { return markdown }
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            try report.jsonData().write(to: outDir.appending(path: "scan-gap-report.json"), options: .atomic)
            try Data(markdown.utf8).write(to: outDir.appending(path: "scan-gap-report.md"), options: .atomic)
            return markdown + "Wrote scan-gap-report.json and scan-gap-report.md to \(outDir.path)\n"
        }
    }

    private static func images(in directory: URL) throws -> [URL] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else {
            throw MeasureError.directoryNotFound(directory.path)
        }
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )
        .filter { supportedExtensions.contains($0.pathExtension.lowercased()) }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !urls.isEmpty else { throw MeasureError.noImagesFound(directory.path) }
        return urls
    }

    /// Decodes, measures and releases one image at a time: a 24 MP frame takes about 1 GB.
    private static func measure(_ urls: [URL], settings: ScanGapReport.Settings) throws -> [ScanGapReport.ImageReport] {
        try urls.map { url in
            try autoreleasepool {
                let frame = try MeasuredFrame(contentsOf: url, frameWidthMillimetres: settings.frameWidthMillimetres)
                return ScanGapReport.ImageReport.measure(frame, settings: settings)
            }
        }
    }
}
