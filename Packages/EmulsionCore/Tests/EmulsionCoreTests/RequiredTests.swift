import Foundation
import Testing

/// Tests no cleanup may remove or rename: MOV-147's guards against Apple's lazy RAW decode, and MOV-166's against
/// concurrent renders on the shared caching context (docs/ENGINE.md). Each must stay an `@Test` function in this
/// target. CI also checks that this file still declares `requiredTestsExist`.
struct RequiredTests {
    static let names = [
        "everyRenderCachesIntermediates", "viewfinderRendersOnlyCameraFrames", "developNeverSetsContrastToZero",
        "everyRAWDevelopIsAnOwnedBuffer", "developIsTheDecodeInHalfFloat", "concurrentDevelopsMatchADevelopMadeAlone",
    ]

    /// The names in `names` with no `@Test func <name>(` in this target's sources.
    static func missing(from sources: String) -> [String] {
        names.filter { sources.range(of: #"@Test[^{}]{0,300}?\bfunc \#($0)\("#, options: .regularExpression) == nil }
    }

    @Test func requiredTestsExist() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let sources = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
            .map { try String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n")
        let missing = Self.missing(from: sources)
        #expect(missing.isEmpty, "required tests missing or renamed (MOV-147, MOV-166): \(missing.joined(separator: ", "))")
    }

    /// Changing the list is a deliberate, reviewed edit (Tests/AGENTS.md), never part of a cleanup.
    @Test func theListIsTheSixGuards() {
        #expect(Set(Self.names).count == 6)
        #expect(Self.missing(from: "@Test func everyRenderCachesIntermediates() {}") == Array(Self.names.dropFirst()))
    }
}
