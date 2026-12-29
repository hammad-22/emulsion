import Foundation
import Testing

@testable import EmulsionCore

/// The Metal compiler records each source file's absolute path, which published the build Mac's folders (MOV-123);
/// `Tools/build-kernels.sh` avoids it.
struct MetallibPathTests {
    private static let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Sources/EmulsionCore/Resources/Kernels")

    /// All six, not only this platform's.
    @Test func metallibsHoldNoLocalPath() throws {
        let metallibs = try FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "metallib" }
        #expect(metallibs.count == 6)
        for url in metallibs {
            let data = try Data(contentsOf: url)
            for text in ["/Users/", "/Packages/EmulsionCore/Kernels/"] {
                #expect(data.firstRange(of: Data(text.utf8)) == nil, "\(url.lastPathComponent) contains \(text)")
            }
        }
    }
}
