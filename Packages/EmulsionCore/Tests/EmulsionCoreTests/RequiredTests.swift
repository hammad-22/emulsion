import Foundation
import Testing

/// Tests no cleanup may remove or rename: MOV-147's guards against Apple's lazy RAW decode (docs/ENGINE.md). Each
/// must stay an `@Test` function in this target. CI also checks that this file still declares `requiredTestsExist`.
struct RequiredTests {
    static let names = [
        "everyRenderCachesIntermediates", "viewfinderRendersOnlyCameraFrames", "developNeverSetsContrastToZero",
        "everyRAWDevelopIsAnOwnedBuffer", "developIsTheDecodeInHalfFloat",
    ]

    /// The names in `names` with no `@Test func <name>(` in this target's sources.
    static func missing(from sources: String) -> [String] {
        names.filter { sources.range(of: #"@Test[^{}]{0,300}?\bfunc \#($0)\("#, options: .regularExpression) == nil }
    }

    /// This file, whose own examples are strings, not guards.
    static let checker = URL(fileURLWithPath: #filePath)

    /// This target's test sources that count: every Swift file beside this one, but not this one.
    static func scannedSources() throws -> [(url: URL, text: String)] {
        try FileManager.default.contentsOfDirectory(at: checker.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != checker.lastPathComponent }
            .map { ($0, try String(contentsOf: $0, encoding: .utf8)) }
    }

    @Test func requiredTestsExist() throws {
        let missing = Self.missing(from: try Self.scannedSources().map(\.text).joined(separator: "\n"))
        #expect(missing.isEmpty, "required tests missing or renamed (MOV-147): \(missing.joined(separator: ", "))")
    }

    /// A cleanup renaming any one guard is caught. This file's own example once counted as the first guard, so deleting
    /// the real one passed (Capy review of #74); were it scanned again, its unrenamed example would fail this.
    @Test(arguments: names)
    func renamingAGuardIsCaught(_ name: String) throws {
        let sources = try Self.scannedSources().map { file in
            file.url == Self.checker ? file.text : file.text.replacingOccurrences(of: "func \(name)(", with: "func \(name)Renamed(")
        }
        #expect(Self.missing(from: sources.joined(separator: "\n")) == [name])
    }

    /// Changing the list is a deliberate, reviewed edit (Tests/AGENTS.md), never part of a cleanup.
    @Test func theListIsMOV147sFiveGuards() {
        #expect(Set(Self.names).count == 5)
        #expect(Self.missing(from: "@Test func everyRenderCachesIntermediates() {}") == Array(Self.names.dropFirst()))
    }
}
