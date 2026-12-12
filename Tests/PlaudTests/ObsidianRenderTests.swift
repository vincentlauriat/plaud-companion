import XCTest

final class ObsidianRenderTests: XCTestCase {
    let paris = TimeZone(identifier: "Europe/Paris")!
    let table = ObsidianPeople.parse(ObsidianPeople.seed + "- Rami B. → Rami\n")
    let meeting = ObsidianMeeting(
        plaudID: "f_1", title: "Point projet Rami", date: PlaudDate.parse("2026-12-10T13:30:00"),
        durationMs: 2_520_000, summary: "Résumé court",
        notes: [(title: "Actions", markdown: "- [ ] devis")], speakerLabels: ["Rami B.", "Vincent"],
        segments: [ObsidianSegment(startMs: 0, speaker: "Rami B.", text: "a"),
                   ObsidianSegment(startMs: 1000, speaker: "Rami B.", text: "b"),
                   ObsidianSegment(startMs: 62000, speaker: "Vincent", text: "c")])

    func testBaseNameSanitizes() {
        let d = PlaudDate.parse("2026-12-10T13:30:00")!
        XCTAssertEqual(ObsidianRender.baseName(title: "Point: projet/[[Rami]]?", date: d, timeZone: paris), "2026-12-10 — Point projetRami")
        XCTAssertEqual(ObsidianRender.baseName(title: "  ##  ", date: d, timeZone: paris), "2026-12-10 — Sans titre")
        XCTAssertLessThanOrEqual(ObsidianRender.baseName(title: String(repeating: "a", count: 300), date: d, timeZone: paris).count, 120)
        XCTAssertEqual(ObsidianRender.baseName(title: "x", date: nil, timeZone: paris), "0000-00-00 — x")
    }
    func testHeadFrontMatterAndMarker() {
        let head = ObsidianRender.noteHead(meeting, people: table, aliases: ["Point projet Rami"], transcriptBase: "2026-12-10 — Point projet Rami (transcription)", timeZone: paris)
        XCTAssertTrue(head.hasPrefix("---\ntype: meeting\nsource: plaud\nplaud_id: \"f_1\"\ndate: 2026-12-10T14:30:00+01:00\n"))
        XCTAssertTrue(head.contains("participants:\n  - \"[[Rami]]\"\n"))
        XCTAssertFalse(head.contains("[[Vincent"))
        XCTAssertTrue(head.contains("duration_min: 42\n"))
        XCTAssertTrue(head.contains("aliases: [\"Point projet Rami\"]\n"))
        XCTAssertTrue(head.contains("\n## Résumé\n"))
        XCTAssertTrue(head.contains("\n## Actions\n"))
        XCTAssertTrue(head.hasSuffix(ObsidianRender.marker + "\n"))
    }
    func testMergeKeepsUserPartByteForByte() {
        let user = "## Mes notes\n\nRappeler Rami  \n- [ ] devis\n"
        let old = "old head\n" + ObsidianRender.marker + "\n" + user
        XCTAssertEqual(ObsidianRender.merge(newHead: "new head\n" + ObsidianRender.marker + "\n", existing: old),
                       "new head\n" + ObsidianRender.marker + "\n" + user)
    }
    func testMergeWithoutMarkerIsNil() { XCTAssertNil(ObsidianRender.merge(newHead: "x", existing: "no marker here")) }
    func testTranscriptMergesRuns() {
        let t = ObsidianRender.transcript(meeting, people: table, meetingBase: "2026-12-10 — Point projet Rami")
        XCTAssertTrue(t.contains("meeting: \"[[2026-12-10 — Point projet Rami]]\""))
        XCTAssertTrue(t.contains("**[00:00] Rami** — a b\n\n**[01:02] Vincent** — c"))
    }
}
