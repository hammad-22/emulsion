import Testing

@testable import EmulsionUI

struct ImportAnnouncementTests {
    @Test(arguments: [(0, "Imported 0 photos"), (1, "Imported 1 photo"), (2, "Imported 2 photos")])
    func countIsSpokenAsWords(count: Int, words: String) {
        #expect(String(importedAnnouncement(count: count).characters) == words)
    }
}
