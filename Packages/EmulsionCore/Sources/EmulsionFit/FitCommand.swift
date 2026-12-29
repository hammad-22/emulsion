import Foundation

/// A parsed `emulsion-fit` command line. Options are `--name value` pairs, each at most once.
enum FitCommand: Equatable {
    case help
    case list(manifests: URL?, data: URL?)
    case check(manifests: URL?, data: URL?)
    /// Whether every stock the engine ships has a passing fitting report (`StockLibraryGate`).
    case library(manifests: URL?)
    case negative(NegativeOptions)
    case dyes(DyesOptions)
    case paper(PaperOptions)
    case slide(SlideOptions)
    case upsample(out: URL?)
    case sensor(out: URL?, cameras: URL?, showHelp: Bool)

    /// What `negative`, `dyes`, `paper` and `slide` share: the stock, where to write, and where its data and the standards tables are.
    struct StockOptions: Equatable {
        static let names: Set<String> = ["--stock", "--out", "--data", "--manifests", "--standards"]

        var stock: String
        var out: URL
        var manifests: URL?
        var data: URL?
        /// nil: `EMULSION_STANDARDS_DIR`, else `standards` beside the reference-data directory.
        var standards: URL?
    }

    struct NegativeOptions: Equatable {
        var shared: StockOptions
        var base: URL?
        var midGrayLogExposure: Double?
        var fitDate: String?
        var name: String?
        /// Also write the bundled default made from this fit here (`FittedStock.bundledDefault(from:)`).
        var bundledDefault: URL? = nil
    }

    struct PaperOptions: Equatable {
        var shared: StockOptions
        /// The camera negative printed on the paper.
        var negative = FittedStock.defaultSourceStock
        var surfaceReflectance = PaperReflection.glossySurfaceReflectance
        /// nil: whichever best rebuilds the sheet's neutral.
        var dyeCurves: PaperDyeCurves?
    }

    struct SlideOptions: Equatable {
        var shared: StockOptions
        /// nil: the chart's camera stop 0.
        var midGrayLogExposure: Double?
    }

    struct DyesOptions: Equatable {
        var shared: StockOptions
        /// Separated-dye reference stock ID used as basis prior for composite-only still C-41 stocks (MOV-220).
        var priorStock: String? = nil
        /// Maximum bounded wavelength shift (nm) allowed when adapting the dye prior (default 15 nm).
        var maxWavelengthShiftNm: Double? = nil
    }

    /// `--manifests`, when the command takes it.
    var manifestsDirectory: URL? {
        switch self {
        case .help, .upsample, .sensor: nil
        case .list(let manifests, _), .check(let manifests, _), .library(let manifests): manifests
        case .negative(let options): options.shared.manifests
        case .dyes(let options): options.shared.manifests
        case .paper(let options): options.shared.manifests
        case .slide(let options): options.shared.manifests
        }
    }

    /// `--data`, when the command takes it: the local reference data (traced CSVs).
    var dataDirectory: URL? {
        switch self {
        case .help, .library, .upsample, .sensor: nil
        case .list(_, let data), .check(_, let data): data
        case .negative(let options): options.shared.data
        case .dyes(let options): options.shared.data
        case .paper(let options): options.shared.data
        case .slide(let options): options.shared.data
        }
    }

    static let usage = """
        Usage:
          emulsion-fit list [--data <dir>] [--manifests <dir>]
          emulsion-fit check [--data <dir>] [--manifests <dir>]
          emulsion-fit library [--manifests <dir>]
          emulsion-fit negative --stock <id> --out <dir> [--standards <dir>] [--data <dir>] [--manifests <dir>]
                                [--base <stock.json>]
                                [--mid-gray-log-exposure <log10 lux-s>] [--fit-date YYYY-MM-DD] [--name <text>]
                                [--bundled-default <file>]
          emulsion-fit dyes --stock <id> --out <dir> [--standards <dir>] [--data <dir>] [--manifests <dir>]
                            [--prior-stock <id>] [--max-shift-nm <nm>]
          emulsion-fit paper --stock <id> --out <dir> [--negative <id>] [--standards <dir>] [--data <dir>] [--manifests <dir>]
                             [--surface-reflectance <0 to 1>]
                             [--dye-curves \(PaperDyeCurves.allCases.map(\.rawValue).joined(separator: "|"))]
          emulsion-fit slide --stock <id> --out <dir> [--mid-gray-log-exposure <log10 lux-s>] [--standards <dir>] [--data <dir>]
                             [--manifests <dir>]
          emulsion-fit upsample [--out <dir>]
          emulsion-fit sensor [--out <dir>] [--cameras <dir>] [--help]

        --data       reference data: the traced curve CSVs, <dir>/<stock>/<chart>.csv. They are not published:
                     re-trace them with Tools/stock-digitizing/digitize.py. Default: $\(DigitizedStock.referenceDataEnvironmentVariable),
                     else ~/\(DigitizedStock.defaultReferenceDataPath). check, negative, dyes, paper and slide need it;
                     list shows sample counts when it exists.
        --manifests  stock manifests, and for library the fitting reports beside them (default: the bundled ones).
        --standards  standards tables (negative, dyes, paper and slide; not published). Default: $\(StandardsTables.environmentVariable),
                     else \(StandardsTables.siblingFolderName)/ beside the reference data.
        --mid-gray-log-exposure  negative and slide: where mid-gray sits on the chart (default: its camera stop 0).
        --bundled-default  negative, \(FittedStock.defaultSourceStock) only: also write the engine's bundled default
                     (named "\(FittedStock.bundledDefaultName)", no film brand in its provenance) to <file>.
        --prior-stock  dyes, composite-only still C-41 stocks: separated-dye camera-negative stock ID used as dye prior.
        --max-shift-nm  dyes, composite-only still C-41 stocks: max bounded dye wavelength shift in nm (default 15).
        --negative   paper: the camera negative printed on it (default \(FittedStock.defaultSourceStock)).
        --surface-reflectance  paper: glare off the surface (default \(PaperReflection.glossySurfaceReflectance), glossy; assumed).
        --dye-curves  paper: what the sheet's dye chart plots (default: whichever best rebuilds its neutral).
        """

    init(arguments: [String]) throws(CommandLineError) {
        guard let command = arguments.first else { throw .missingCommand }
        let allowed: Set<String> =
            switch command {
            case "help", "--help", "-h": []
            case "list", "check": ["--data", "--manifests"]
            case "library": ["--manifests"]
            case "negative": StockOptions.names.union(["--base", "--mid-gray-log-exposure", "--fit-date", "--name", "--bundled-default"])
            case "dyes": StockOptions.names.union(["--prior-stock", "--max-shift-nm"])
            case "paper": StockOptions.names.union(["--negative", "--surface-reflectance", "--dye-curves"])
            case "slide": StockOptions.names.union(["--mid-gray-log-exposure"])
            case "upsample": ["--out"]
            case "sensor": ["--out", "--cameras"]
            default: throw .unknownCommand(command)
            }
        if command == "sensor",
            arguments.dropFirst().elementsEqual(["--help"]) || arguments.dropFirst().elementsEqual(["-h"])
        {
            self = .sensor(out: nil, cameras: nil, showHelp: true)
            return
        }
        let options = try Self.options(Array(arguments.dropFirst()), allowed: allowed, command: command)
        let manifests = options["--manifests"].map(Self.directory)
        let data = options["--data"].map(Self.directory)
        switch command {
        case "list": self = .list(manifests: manifests, data: data)
        case "check": self = .check(manifests: manifests, data: data)
        case "library": self = .library(manifests: manifests)
        case "upsample": self = .upsample(out: options["--out"].map(Self.directory))
        case "sensor":
            self = .sensor(
                out: options["--out"].map(Self.directory), cameras: options["--cameras"].map(Self.directory), showHelp: false)
        case "dyes":
            self = .dyes(
                DyesOptions(
                    shared: try Self.stockOptions(options, command: command),
                    priorStock: options["--prior-stock"],
                    maxWavelengthShiftNm: try options["--max-shift-nm"].map { text throws(CommandLineError) in
                        guard let value = Double(text), value.isFinite, value >= 0 else {
                            throw .invalidNonNegativeNumber(option: "--max-shift-nm", text: text)
                        }
                        return value == 0 ? 0.0 : value
                    }))
        case "paper": self = .paper(try Self.paperOptions(options, command: command))
        case "slide":
            self = .slide(
                SlideOptions(
                    shared: try Self.stockOptions(options, command: command), midGrayLogExposure: try Self.midGrayLogExposure(options)))
        case "negative":
            self = .negative(
                NegativeOptions(
                    shared: try Self.stockOptions(options, command: command), base: options["--base"].map { URL(filePath: $0) },
                    midGrayLogExposure: try Self.midGrayLogExposure(options),
                    fitDate: try options["--fit-date"].map { text throws(CommandLineError) in
                        guard Self.isCalendarDate(text) else { throw .invalidDate(option: "--fit-date", text: text) }
                        return text
                    },
                    name: options["--name"], bundledDefault: options["--bundled-default"].map { URL(filePath: $0) }))
        default: self = .help
        }
    }

    private static func directory(_ path: String) -> URL { URL(filePath: path, directoryHint: .isDirectory) }

    private static func stockOptions(_ options: [String: String], command: String) throws(CommandLineError) -> StockOptions {
        guard let stock = options["--stock"] else { throw .missingOption("--stock", command: command) }
        guard let out = options["--out"] else { throw .missingOption("--out", command: command) }
        return StockOptions(
            stock: stock, out: directory(out), manifests: options["--manifests"].map(directory), data: options["--data"].map(directory),
            standards: options["--standards"].map(directory))
    }

    private static func midGrayLogExposure(_ options: [String: String]) throws(CommandLineError) -> Double? {
        let option = "--mid-gray-log-exposure"
        guard let text = options[option] else { return nil }
        guard let value = Double(text), value.isFinite else { throw .invalidNumber(option: option, text: text) }
        return value
    }

    private static func paperOptions(_ options: [String: String], command: String) throws(CommandLineError) -> PaperOptions {
        var paper = PaperOptions(shared: try stockOptions(options, command: command))
        if let negative = options["--negative"] { paper.negative = negative }
        if let text = options["--surface-reflectance"] {
            guard let value = Double(text), (0..<1).contains(value) else {
                throw .numberOutOfRange(option: "--surface-reflectance", text: text, allowed: "at least 0 and below 1")
            }
            paper.surfaceReflectance = value
        }
        if let text = options["--dye-curves"] {
            guard let value = PaperDyeCurves(rawValue: text) else {
                throw .invalidChoice(option: "--dye-curves", text: text, allowed: PaperDyeCurves.allCases.map(\.rawValue))
            }
            paper.dyeCurves = value
        }
        return paper
    }

    private static func options(_ arguments: [String], allowed: Set<String>, command: String) throws(CommandLineError) -> [String: String] {
        var options: [String: String] = [:]
        var remaining = arguments[...]
        while let option = remaining.popFirst() {
            guard allowed.contains(option) else { throw .unknownOption(option, command: command) }
            guard let value = remaining.popFirst(), !value.hasPrefix("--") else { throw .missingValue(option: option) }
            guard options[option] == nil else { throw .duplicateOption(option) }
            options[option] = value
        }
        return options
    }

    /// `YYYY-MM-DD` naming a real day of the Gregorian calendar.
    private static func isCalendarDate(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [4, 2, 2], parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else {
            return false
        }
        let numbers = parts.compactMap { Int($0) }
        let components = DateComponents(year: numbers[0], month: numbers[1], day: numbers[2])
        return components.isValidDate(in: Calendar(identifier: .gregorian))
    }
}
