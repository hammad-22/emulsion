import CryptoKit
import Foundation
import Testing
import simd

@testable import EmulsionFit

@Suite("Clean-licence spectral library (MOV-208)")
struct SpectralLibraryTests {
    @Test("Planckian blackbody normalizes to 1.0 at 560 nm across preset temperatures")
    func planckianNormalizesAt560nm() {
        let temperatures = [
            PlanckianIlluminant.candleCCT,
            PlanckianIlluminant.warmTungstenCCT,
            PlanckianIlluminant.cieACCT,
            PlanckianIlluminant.studioTungstenCCT,
            PlanckianIlluminant.daylightCCT,
        ]
        for kelvin in temperatures {
            let atRef = PlanckianIlluminant.relativePower(nanometers: PlanckianIlluminant.referenceNanometers, kelvin: kelvin)
            #expect(abs(atRef - 1.0) < 1e-12, "kelvin=\(kelvin) gave \(atRef)")
            let spectrum = PlanckianIlluminant.spectrum(on: .standard, kelvin: kelvin)
            #expect(spectrum.count == SpectralGrid.standard.count)
            #expect(spectrum.allSatisfy { $0.isFinite && $0 > 0 })
        }
    }

    @Test("Unit-area Planckian spectrum conserves discrete energy to 1.0 across grids")
    func unitAreaSpectrumConservesEnergy() {
        let grids = [
            SpectralGrid.standard,
            SpectralGrid(startNanometers: 380, endNanometers: 780, stepNanometers: 1),
            SpectralGrid(startNanometers: 400, endNanometers: 700, stepNanometers: 10),
        ]
        for grid in grids {
            for kelvin in [PlanckianIlluminant.candleCCT, PlanckianIlluminant.cieACCT, PlanckianIlluminant.daylightCCT] {
                let spd = PlanckianIlluminant.unitAreaSpectrum(on: grid, kelvin: kelvin)
                let integral = spd.reduce(0, +) * grid.stepNanometers
                #expect(abs(integral - 1.0) < 1e-12, "integral=\(integral)")
            }
        }
    }

    @Test("Planckian 2856 K matches ISO 11664-2 CIE Illuminant A SPD and analytic observer chromaticity")
    func planckian2856KMatchesCIEA() {
        // Verify exact Planckian SPD against ISO 11664-2 / CIE 15:2004 CIE Illuminant A (c2 = 1.4388e7 nm·K, T = 2856 K).
        let isoC2 = 1.4388e7
        let refLambda = PlanckianIlluminant.referenceNanometers
        let refExpISO = isoC2 / (refLambda * PlanckianIlluminant.cieACCT)
        for lambda in SpectralGrid.standard.wavelengths {
            let actual = PlanckianIlluminant.relativePower(nanometers: lambda, kelvin: PlanckianIlluminant.cieACCT)
            let isoA = pow(refLambda / lambda, 5) * expm1(refExpISO) / expm1(isoC2 / (lambda * PlanckianIlluminant.cieACCT))
            #expect(abs(actual - isoA) / isoA < 1e-4, "lambda=\(lambda): actual=\(actual) isoA=\(isoA)")
        }

        // Under Wyman–Sloan–Shirley (2013) AnalyticObserver (used instead of CC BY-SA CIE CSV tables under MOV-94),
        // the deterministic CIE A integral is xy = (0.446231, 0.408658) — the ~0.0013 offset from tabulated
        // CIE 1931 2° (0.44757, 0.40745) is the analytic observer fit's known residual, not PlanckianIlluminant's.
        let context = SpectralContext(grid: .standard, illuminantKelvin: PlanckianIlluminant.cieACCT)
        let wp = context.whitePoint
        let sum = wp.x + wp.y + wp.z
        let x = wp.x / sum
        let y = wp.y / sum
        #expect(abs(x - 0.446231) < 1e-5, "analytic CIE A x=\(x)")
        #expect(abs(y - 0.408658) < 1e-5, "analytic CIE A y=\(y)")
    }

    @Test("Illuminant resampling preserves narrow-band emission spike energy between grid points")
    func illuminantResamplingPreservesNarrowBandSpike() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Narrow sodium D-line spike peaking at 589 nm (between 585 nm and 590 nm on the 5 nm grid), total area = 1.0.
        let sodiumText = """
            wavelength_nm,relative_power
            380,0.0
            588,0.0
            589,1.0
            590,0.0
            780,0.0
            """
        let sha = try writeFile(sodiumText, named: "sodium.csv", in: dir)
        let manifestJSON = """
            {
              "formatVersion": 1,
              "entries": [
                {
                  "id": "owner-sodium-spike",
                  "file": "sodium.csv",
                  "kind": "illuminant",
                  "source": "Synthetic sodium D-line",
                  "license": "owner-measured",
                  "sha256": "\(sha)",
                  "wavelengthUnit": "nm"
                }
              ]
            }
            """
        try writeFile(manifestJSON, named: SpectralLibraryManifest.fileName, in: dir)

        let library = try SpectralLibrary.load(from: dir, grid: .standard)
        let sodium = try #require(library.sample(id: "owner-sodium-spike"))
        let totalEnergy = sodium.values.reduce(0, +) * SpectralGrid.standard.stepNanometers
        #expect(abs(totalEnergy - 1.0) < 1e-12, "expected conserved energy 1.0, got \(totalEnergy)")
        // 590 nm is index (590 - 380) / 5 = 42; its bin [587.5, 592.5] captures the full [588, 590] spike.
        #expect(abs(sodium.values[42] - 0.2) < 1e-12)
    }

    @Test("Manifest loader loads verified Public Domain USGS v7 (µm + sentinel) and owner-measured lamp SPD")
    func loadsVerifiedUSGSAndOwnerLamp() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Synthetic USGS v7 ASCII file in micrometers with a -1.23e34 deleted-channel sentinel.
        let usgsText = """
            # Synthetic USGS v7 reflectance (um)
            0.350  0.10
            0.400  -1.23e34
            0.550  0.40
            0.780  0.80
            0.850  0.82
            """
        let lampText = """
            wavelength_nm,relative_power
            380,0.0
            450,1.0
            560,0.6
            780,0.02
            """
        let usgsSHA = try writeFile(usgsText, named: "usgs_sample.txt", in: dir)
        let lampSHA = try writeFile(lampText, named: "owner_led.csv", in: dir)

        let manifestJSON = """
            {
              "formatVersion": 1,
              "entries": [
                {
                  "id": "usgs-quartz-synth",
                  "file": "usgs_sample.txt",
                  "kind": "reflectance",
                  "source": "USGS Spectral Library v7 (ds1035)",
                  "license": "public-domain",
                  "copyrighted": false,
                  "sha256": "\(usgsSHA)",
                  "wavelengthUnit": "um"
                },
                {
                  "id": "owner-warm-led",
                  "file": "owner_led.csv",
                  "kind": "illuminant",
                  "source": "Owner spectrometer measurement",
                  "license": "owner-measured",
                  "sha256": "\(lampSHA)",
                  "wavelengthUnit": "nm"
                }
              ]
            }
            """
        try writeFile(manifestJSON, named: SpectralLibraryManifest.fileName, in: dir)

        let library = try SpectralLibrary.load(from: dir, grid: .standard)
        #expect(library.samples.count == 2)
        #expect(library.reflectances.count == 1)
        #expect(library.illuminants.count == 1)

        let refl = try #require(library.sample(id: "usgs-quartz-synth"))
        #expect(refl.values.count == SpectralGrid.standard.count)
        #expect(refl.values.allSatisfy { $0 >= 0 && $0 <= 1 })
        // 550 nm is index (550 - 380) / 5 = 34.
        #expect(abs(refl.values[34] - 0.40) < 1e-12)

        let led = try #require(library.sample(id: "owner-warm-led"))
        #expect(led.values.allSatisfy { $0 >= 0 })
        // 450 nm is index (450 - 380) / 5 = 14; energy-preserving bin average around the peak stays near 1.0.
        #expect(led.values[14] > 0.95 && led.values[14] <= 1.0)
    }

    @Test("Loader rejects non-finite NaN or infinite spectral rows instead of silently interpolating")
    func refusesNonFiniteRows() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let badSHA = try writeFile("wavelength_nm,value\n380,0.0\n450,NaN\n780,0.0\n", named: "nan.csv", in: dir)
        let manifestJSON = """
            {
              "formatVersion": 1,
              "entries": [
                {
                  "id": "nan-lamp",
                  "file": "nan.csv",
                  "kind": "illuminant",
                  "source": "Synthetic bad measurement",
                  "license": "owner-measured",
                  "sha256": "\(badSHA)"
                }
              ]
            }
            """
        try writeFile(manifestJSON, named: SpectralLibraryManifest.fileName, in: dir)

        #expect(throws: FitError.self) {
            _ = try SpectralLibrary.load(from: dir)
        }
    }

    @Test(
        "Manifest refuses copyleft, non-commercial, and proprietary licences (MOV-94)",
        arguments: ["CC BY-SA 4.0", "CC BY-NC-ND 4.0", "All Rights Reserved", "proprietary", "GPL-3.0"]
    )
    func refusesForbiddenLicenses(license: String) throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let csvSHA = try writeFile("wavelength_nm,value\n380,0.5\n780,0.5\n", named: "sample.csv", in: dir)
        let manifestJSON = """
            {
              "formatVersion": 1,
              "entries": [
                {
                  "id": "forbidden-sample",
                  "file": "sample.csv",
                  "kind": "reflectance",
                  "source": "Third-party table",
                  "license": "\(license)",
                  "sha256": "\(csvSHA)"
                }
              ]
            }
            """
        try writeFile(manifestJSON, named: SpectralLibraryManifest.fileName, in: dir)

        #expect(throws: FitError.self) {
            _ = try SpectralLibrary.load(from: dir)
        }
    }

    @Test("Manifest refuses USGS v7 entries marked copyrighted in ds1035.pdf")
    func refusesCopyrightedUSGSEntry() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let csvSHA = try writeFile("wavelength_nm,value\n380,0.5\n780,0.5\n", named: "sample.csv", in: dir)
        let manifestJSON = """
            {
              "formatVersion": 1,
              "entries": [
                {
                  "id": "usgs-copyrighted-item",
                  "file": "sample.csv",
                  "kind": "reflectance",
                  "source": "USGS v7",
                  "license": "public-domain",
                  "copyrighted": true,
                  "sha256": "\(csvSHA)"
                }
              ]
            }
            """
        try writeFile(manifestJSON, named: SpectralLibraryManifest.fileName, in: dir)

        #expect(throws: FitError.self) {
            _ = try SpectralLibrary.load(from: dir)
        }
    }

    @Test("Loader refuses SHA-256 mismatch and out-of-range reflectance values")
    func refusesDigestMismatchAndOutOfRangeReflectance() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try writeFile("wavelength_nm,value\n380,0.5\n780,0.5\n", named: "good.csv", in: dir)
        let badDigestManifest = """
            {
              "formatVersion": 1,
              "entries": [
                {
                  "id": "tampered",
                  "file": "good.csv",
                  "kind": "reflectance",
                  "source": "USGS v7",
                  "license": "public-domain",
                  "sha256": "0000000000000000000000000000000000000000000000000000000000000000"
                }
              ]
            }
            """
        try writeFile(badDigestManifest, named: SpectralLibraryManifest.fileName, in: dir)
        #expect(throws: FitError.self) {
            _ = try SpectralLibrary.load(from: dir)
        }

        let outOfRangeSHA = try writeFile("wavelength_nm,value\n380,0.5\n780,1.25\n", named: "bad.csv", in: dir)
        let outOfRangeManifest = """
            {
              "formatVersion": 1,
              "entries": [
                {
                  "id": "over-unity",
                  "file": "bad.csv",
                  "kind": "reflectance",
                  "source": "USGS v7",
                  "license": "public-domain",
                  "sha256": "\(outOfRangeSHA)"
                }
              ]
            }
            """
        try writeFile(outOfRangeManifest, named: SpectralLibraryManifest.fileName, in: dir)
        #expect(throws: FitError.self) {
            _ = try SpectralLibrary.load(from: dir)
        }
    }

    @Test("Local spectral library skips cleanly when absent and validates when present")
    func localSpectralLibraryIfPresent() throws {
        let dir = SpectralLibrary.defaultDirectory
        guard FileManager.default.fileExists(atPath: dir.path) else {
            return
        }
        let library = try SpectralLibrary.load(from: dir, grid: .standard)
        #expect(!library.samples.isEmpty)
    }

    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "emulsion-spectral-lib-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    private func writeFile(_ text: String, named name: String, in dir: URL) throws -> String {
        let data = Data(text.utf8)
        try data.write(to: dir.appending(path: name), options: .atomic)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
