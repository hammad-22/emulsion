import Foundation
import Testing

@testable import EmulsionFit

/// The Annex C cross-check (MOV-217). The transform here is made up; the real one stays in the owner's local file.
struct AcademyAnnexCTests {
    static let transform = AcademyAnnexC.Transform(
        stock: "synthetic", matrix: [[1.2, -0.1, 0.05], [0.1, 0.9, 0.2], [-0.05, 0.1, 1.1]], offset: [0.1, -0.2, 0.3])
    static let statusMMinimum = [0.2, 0.6, 0.9]

    /// Points whose printing density above minimum follows `transform` exactly, shifted by `shift` D.
    static func points(_ statusM: [[Double]], shift: Double = 0) -> [PrintingDensityConversion.Point] {
        let minimum = transform.printingDensity(statusM: statusMMinimum)
        return statusM.map { above in
            let total = transform.printingDensity(statusM: zip(statusMMinimum, above).map(+))
            return .init(dyeAmounts: above, statusM: above, printingDensity: zip(total, minimum).map { $0 - $1 + shift })
        }
    }

    static func compare(shift: Double = 0) throws -> AcademyAnnexC.Transform.Comparison {
        let neutral = points((0...10).map { Array(repeating: Double($0) * 0.2, count: 3) }, shift: shift)
        let lattice = points(PrintingDensityConversion.lattice(maxAmounts: [1, 1.5, 2]), shift: shift)
        let fitted = try PrintingDensityConversion.fit(.statusMWithOffset, neutralScale: neutral, lattice: lattice)
        return transform.compare(
            fitted, statusMMinimum: statusMMinimum, printingDensityMinimum: transform.printingDensity(statusM: statusMMinimum),
            neutralScale: neutral, lattice: lattice)
    }

    @Test func densitiesOnTheTransformLeaveNoResiduals() throws {
        let comparison = try Self.compare()
        #expect(comparison.maxAbsMatrixDelta < 1e-9)
        #expect(Self.all(comparison).allSatisfy { $0.maxAbs.allSatisfy { $0 < 1e-9 } })
        #expect(comparison.spectral.lattice.sampleCount == 729)
    }

    @Test func aConstantDensityErrorShowsInEveryResidual() throws {
        let comparison = try Self.compare(shift: 0.1)
        #expect(comparison.maxAbsMatrixDelta < 1e-9)
        #expect(Self.all(comparison).allSatisfy { ($0.rms + $0.maxAbs).allSatisfy { abs($0 - 0.1) < 1e-9 } })
    }

    static func all(_ comparison: AcademyAnnexC.Transform.Comparison) -> [PrintingDensityConversion.Residuals] {
        [comparison.spectral, comparison.fitted].flatMap { [$0.neutralScale, $0.lattice] }
    }

    @Test func comparisonCarriesAggregatesOnly() throws {
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.compare())) as? [String: Any])
        #expect(Set(json.keys) == ["fittedModel", "maxAbsMatrixDelta", "rmsMatrixDelta", "spectral", "fitted"])
    }

    @Test func aMissingFileSkipsTheCrossCheck() throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(try AcademyAnnexC.loadIfPresent(from: directory, manifest: Self.manifest(sha256: "00")) == nil)
    }

    @Test func aPresentFileMustMatchTheManifestAndTheFormat() throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: AcademyAnnexC.file)
        let valid = Data(
            #"{"formatVersion": 1, "transforms": [{"stock": "synthetic", "matrix": [[1.2, -0.1, 0.05], [0.1, 0.9, 0.2], [-0.05, 0.1, 1.1]], "offset": [0.1, -0.2, 0.3]}]}"#
                .utf8)
        try valid.write(to: url)
        let digest = DigitizedChart.sha256(of: valid)

        #expect(throws: FitError.checksumMismatch(file: url.path, expected: "00", found: digest)) {
            try AcademyAnnexC.loadIfPresent(from: directory, manifest: Self.manifest(sha256: "00"))
        }
        #expect(throws: FitError.invalidManifest(file: "standards-manifest.json", reason: "no entry for \(AcademyAnnexC.file).")) {
            try AcademyAnnexC.loadIfPresent(from: directory, manifest: StandardsManifest(formatVersion: 1, files: []))
        }
        let loaded = try #require(try AcademyAnnexC.loadIfPresent(from: directory, manifest: Self.manifest(sha256: digest)))
        #expect(loaded.annexC.transform(forStock: "synthetic") == Self.transform)
        #expect(loaded.annexC.transform(forStock: "other") == nil)
        #expect(loaded.provenance.file == AcademyAnnexC.file)

        let short = Data(#"{"formatVersion": 1, "transforms": [{"stock": "s", "matrix": [[1, 0, 0]], "offset": [0, 0, 0]}]}"#.utf8)
        try short.write(to: url)
        #expect(throws: FitError.self) {
            try AcademyAnnexC.loadIfPresent(from: directory, manifest: Self.manifest(sha256: DigitizedChart.sha256(of: short)))
        }
    }

    static let localFileAvailable =
        DyeSetDataTests.standardsAvailable
        && FileManager.default.fileExists(atPath: DyeSetDataTests.standardsDirectory.appending(path: AcademyAnnexC.file).path)

    /// Needs the owner's local reference data, standards tables and Annex C file; CI skips it.
    @Test(.enabled(if: localFileAvailable), arguments: ["kodak-vision3-250d-5207", "kodak-vision3-500t-5219"])
    func digitizedDyeSetsAgreeWithAnnexC(stock: String) throws {
        try #require(StockDataTests.presentStocks.contains(stock))
        let report =
            stock == DyeSetDataTests.stock
            ? try DyeSetDataTests.report()
            : try NegativeDyeSetReport.making(
                StockDataTests.load(stock), standards: StandardsTables.load(from: DyeSetDataTests.standardsDirectory), tool: "test")
        let comparison = try #require(report.academyAnnexC)
        #expect(report.standards.contains { $0.file == AcademyAnnexC.file })
        // The bounds docs/FILM-THEORY.md G-1 states for both stocks.
        #expect(comparison.maxAbsMatrixDelta < 0.0125, "\(stock): \(comparison.maxAbsMatrixDelta)")
        #expect(comparison.spectral.neutralScale.rms.allSatisfy { $0 < 0.0195 }, "\(stock): \(comparison.spectral.neutralScale.rms)")
        #expect(comparison.spectral.lattice.maxAbs.allSatisfy { $0 < 0.1105 }, "\(stock): \(comparison.spectral.lattice.maxAbs)")
        #expect(NegativeDyeSetSummary.text(report).contains("Annex C cross-check"))
    }

    private static func manifest(sha256: String) -> StandardsManifest {
        StandardsManifest(
            formatVersion: 1, files: [.init(file: AcademyAnnexC.file, standard: "", edition: "", table: "", source: "", sha256: sha256)])
    }

    private static func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "emulsion-annex-c-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
