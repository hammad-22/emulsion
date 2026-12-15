import Foundation

/// Parsed command line for `emulsion-measure` (MOV-175).
public enum MeasureCommand: Equatable, Sendable {
    case help
    case compare(reference: URL, render: URL, out: URL?, frameWidthMillimetres: Double)

    public static let usage = """
        Usage:
          emulsion-measure --reference <dir> --render <dir> [--out <dir>] [--frame-width-mm <mm>]
          emulsion-measure --help

        Measures whole-frame grain, halation rims, and tone/color on reference film scans vs renders
        and emits numbers-only JSON and Markdown gap reports (never image crops).
        """

    public init(arguments: [String]) throws(MeasureError) {
        if arguments.isEmpty || arguments == ["--help"] || arguments == ["-h"] || arguments == ["help"] {
            self = .help
            return
        }
        var seen: Set<String> = []
        var reference: URL?
        var render: URL?
        var out: URL?
        var frameWidth = MeasuredFrame.defaultFrameWidthMillimetres

        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--reference", "--render", "--out", "--frame-width-mm":
                guard seen.insert(arg).inserted else { throw .duplicateOption(arg) }
                guard index + 1 < arguments.count else { throw .missingValue(arg) }
                let value = arguments[index + 1]
                guard !value.isEmpty, !value.hasPrefix("--") else { throw .missingValue(arg) }
                index += 2
                switch arg {
                case "--reference": reference = URL(filePath: value, directoryHint: .isDirectory)
                case "--render": render = URL(filePath: value, directoryHint: .isDirectory)
                case "--out": out = URL(filePath: value, directoryHint: .isDirectory)
                case "--frame-width-mm":
                    guard let parsed = Double(value), parsed.isFinite, parsed > 0 else {
                        throw .invalidNumber(option: arg, text: value)
                    }
                    frameWidth = parsed
                default: break
                }
            default:
                throw .unknownOption(arg)
            }
        }
        guard let reference else { throw .missingCommandLineOption("--reference") }
        guard let render else { throw .missingCommandLineOption("--render") }
        self = .compare(reference: reference, render: render, out: out, frameWidthMillimetres: frameWidth)
    }
}
