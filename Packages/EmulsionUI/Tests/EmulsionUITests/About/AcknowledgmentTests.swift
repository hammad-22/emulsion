import Foundation
import Testing

@testable import EmulsionUI

/// The notices file is in the repository, not in the apps.
struct AcknowledgmentTests {
    private let notices: String

    init() throws {
        let root = (0..<6).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        notices = try String(contentsOf: root.appending(path: "THIRD_PARTY_NOTICES.md"), encoding: .utf8)
    }

    @Test func everyNoticeForTheAppsIsShown() throws {
        let section = try #require(notices.components(separatedBy: "\n## ").first { $0.hasPrefix("In the apps") })
        let rows = section.split(separator: "\n").filter { $0.hasPrefix("| ") }.dropFirst(2)
        try #require(rows.count == Acknowledgment.all.count)
        for (row, item) in zip(rows, Acknowledgment.all) {
            let columns = row.components(separatedBy: " | ")
            try #require(columns.count == 4)
            #expect(columns[0].contains(item.title))
            #expect(columns[0].contains("changed") == item.isChanged, "\(item.title)")
            let source = try #require(item.source)
            #expect(columns[2].contains(source.absoluteString))
            for word in item.credit.components(separatedBy: CharacterSet.alphanumerics.inverted) where !word.isEmpty {
                #expect(columns[2].contains(word), "\(item.title): \(word)")
            }
            let license = try #require(Self.firstLicense(in: columns[3]))
            #expect(Self.firstLicense(in: String(localized: item.terms)) == license, "\(item.title)")
            #expect(columns[3].contains("text below") == (item.licenseText != nil), "\(item.title)")
        }
    }

    @Test func licenseTextMatchesTheNotices() throws {
        let item = try #require(Acknowledgment.all.first { $0.title == "Hash without Sine" })
        let section = try #require(notices.components(separatedBy: "\n### MIT: Hash without Sine\n").last)
        let text = try #require(section.components(separatedBy: "\n### ").first)
        #expect(item.licenseText == text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func firstLicense(in terms: String) -> String? {
        let found = ["MIT", "Public domain", "CC BY 4.0", "CC BY-ND 3.0"].compactMap { name in
            terms.range(of: name).map { (name: name, start: $0.lowerBound) }
        }
        return found.min { $0.start < $1.start }?.name
    }
}
