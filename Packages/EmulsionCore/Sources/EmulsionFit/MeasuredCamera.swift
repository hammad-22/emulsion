import Foundation

/// One camera's measured spectral sensitivities, read from a local file in the layout of
/// AcademySoftwareFoundation/rawtoaces-data. Never committed; only error figures leave this Mac.
struct MeasuredCamera {
    static let requiredLicense = "Apache-2.0"

    let maker: String
    /// [R, G, B] on `SpectralGrid.standard`, negative readings clamped to zero.
    let curves: [[Double]]

    init(maker: String, curves: [[Double]]) {
        self.maker = maker
        self.curves = curves
    }

    init(json: Data, file: String) throws(FitError) {
        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: json)
        } catch {
            throw .invalidTable(file: file, reason: "not a camera sensitivity file (\(error.localizedDescription))")
        }
        guard document.header.license == Self.requiredLicense else {
            throw .invalidTable(file: file, reason: "declares no \(Self.requiredLicense) license")
        }
        guard document.spectralData.index["main"] == ["R", "G", "B"], let table = document.spectralData.data["main"] else {
            throw .invalidTable(file: file, reason: "has no R, G, B table")
        }
        let rows = Dictionary(table.compactMap { key, values in Double(key).map { ($0, values) } }, uniquingKeysWith: { first, _ in first })
        var curves = [[Double]](repeating: [], count: 3)
        for wavelength in SpectralGrid.standard.wavelengths {
            guard let row = rows[wavelength], row.count == 3, row.allSatisfy(\.isFinite) else {
                throw .invalidTable(file: file, reason: "has no R, G, B values at \(Int(wavelength)) nm")
            }
            for channel in 0..<3 { curves[channel].append(max(0, row[channel])) }
        }
        guard curves.allSatisfy({ ($0.max() ?? 0) > 0 }) else {
            throw .invalidTable(file: file, reason: "has an empty channel")
        }
        self.init(maker: document.header.manufacturer, curves: curves)
    }

    static func load(from folder: URL) throws -> [MeasuredCamera] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { try MeasuredCamera(json: Data(contentsOf: $0), file: $0.lastPathComponent) }
    }

    private struct Document: Decodable {
        struct Header: Decodable {
            let manufacturer: String
            let license: String?
        }
        struct SpectralData: Decodable {
            let index: [String: [String]]
            let data: [String: [String: [Double]]]
        }
        let header: Header
        let spectralData: SpectralData

        enum CodingKeys: String, CodingKey {
            case header
            case spectralData = "spectral_data"
        }
    }
}
