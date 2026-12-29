import Foundation
import Testing

@testable import EmulsionUI

struct AcknowledgmentTests {
    /// The notices file is in the repository, not in the apps.
    private static func notices() throws -> String {
        let root = (0..<6).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        return try String(contentsOf: root.appending(path: "THIRD_PARTY_NOTICES.md"), encoding: .utf8)
    }

    @Test func everyNoticeForTheAppsIsShown() throws {
        let notices = try Self.notices()
        let section = try #require(notices.components(separatedBy: "\n## ").first { $0.hasPrefix("In the apps") })
        let rows = section.split(separator: "\n").filter { $0.hasPrefix("| ") && !$0.hasPrefix("| What") && !$0.hasPrefix("| ---") }
        #expect(rows.count == Acknowledgment.all.count)
        for (row, item) in zip(rows, Acknowledgment.all) {
            #expect(row.contains(item.title))
            #expect(row.contains(try #require(item.source).absoluteString))
        }
    }

    @Test func licenseTextMatchesTheNotices() throws {
        let texts = Acknowledgment.all.compactMap(\.licenseText)
        #expect(texts.count == 1)
        let notices = try Self.notices()
        for text in texts { #expect(notices.contains(text)) }
    }
}
