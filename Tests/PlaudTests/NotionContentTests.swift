import XCTest

final class NotionContentTests: XCTestCase {
    private let notes: [(title: String, markdown: String)] = [(title: "Résumé", markdown: "- point"), (title: "", markdown: "texte")]

    func testBodyJoinsMetaAndSections() {
        XCTAssertEqual(NotionContent.body(dateText: "10 déc. 2026 à 14:30", duration: "42m00s", notes: notes),
                       "> 10 déc. 2026 à 14:30 · 42m00s\n\n## Résumé\n\n- point\n\ntexte")
        XCTAssertEqual(NotionContent.body(dateText: "", duration: "", notes: []), "")
    }

    /// The hash uses the raw UTC timestamp, never the displayed date (locale + local zone), and
    /// matches the pre-UTC-fix input, where the unparsed raw string was displayed.
    func testHashInputUsesRawUTCDate() {
        let input = NotionContent.hashInput(title: "Point", rawDate: "2026-12-10T13:30:00.157000",
                                            duration: "42m00s", notes: notes, schemaSignature: "Date:date")
        XCTAssertEqual(input, "Point\n> 2026-12-10T13:30:00.157000 · 42m00s\n\n## Résumé\n\n- point\n\ntexte\nDate:date")
    }
}
