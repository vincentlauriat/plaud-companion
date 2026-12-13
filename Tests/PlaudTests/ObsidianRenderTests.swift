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

    func testBaseNameControlCharsAndByteCap() {
        let d = PlaudDate.parse("2026-12-10T13:30:00")!
        let n = ObsidianRender.baseName(title: "a\nb\t\tc", date: d, timeZone: paris)
        XCTAssertEqual(n, "2026-12-10 — a b c")
        let cjk = ObsidianRender.baseName(title: String(repeating: "会", count: 150), date: d, timeZone: paris)
        XCTAssertLessThanOrEqual(cjk.utf8.count, 200)
        XCTAssertFalse(cjk.isEmpty)
        XCTAssertTrue(("2026-12-10 — " + String(repeating: "会", count: 150)).hasPrefix(cjk))
    }
    func testHostileAliasAndHeadings() {
        let m = ObsidianMeeting(plaudID: "f\r1", title: "x\ny", date: nil, durationMs: nil, summary: nil,
                                notes: [(title: "\n", markdown: "m")], speakerLabels: [], segments: [])
        let head = ObsidianRender.noteHead(m, people: table, aliases: ["He said \"hi\": [[x]] \\"], transcriptBase: "t", timeZone: paris)
        XCTAssertTrue(head.contains("aliases: [\"He said \\\"hi\\\": [[x]] \\\\\"]\n"))
        XCTAssertTrue(head.contains("plaud_id: \"f 1\"\n"))
        XCTAssertFalse(head.contains("date:"))
        XCTAssertTrue(head.contains("\n# x y\n"))
        XCTAssertTrue(head.contains("\n## Sans titre\n"))
    }
    func testTranscriptNilSpeakerAndHours() {
        let m = ObsidianMeeting(plaudID: "f", title: "t", date: nil, durationMs: nil, summary: nil, notes: [],
                                speakerLabels: [], segments: [ObsidianSegment(startMs: 0, speaker: nil, text: "z"),
                                                              ObsidianSegment(startMs: 3_723_000, speaker: "Vincent", text: "w")])
        let t = ObsidianRender.transcript(m, people: table, meetingBase: "b")
        XCTAssertTrue(t.contains("**[00:00] ?** — z"))
        XCTAssertTrue(t.contains("**[1:02:03] Vincent** — w"))
    }
    func testMergeIsLineAnchored() {
        let marker = ObsidianRender.marker
        let old = "text \(marker) inline\n\(marker)\nuser\n"
        XCTAssertEqual(ObsidianRender.merge(newHead: "H\(marker)\n", existing: old), "H\(marker)\nuser\n")
        XCTAssertNil(ObsidianRender.merge(newHead: "H", existing: "a \(marker) b"))
    }
    func testMergeCRLF() {
        let user = "## Mes notes\r\n\r\nline\r\n"
        let old = "head\r\n" + ObsidianRender.marker + "\r\n" + user
        XCTAssertEqual(ObsidianRender.merge(newHead: "new\n" + ObsidianRender.marker + "\n", existing: old),
                       "new\n" + ObsidianRender.marker + "\n" + user)
    }

    func testWikiTargetStripsLinkSyntaxAndSlashes() {
        XCTAssertEqual(ObsidianRender.wikiTarget("R. [B]ensaid|alias#h^b"), "R. Bensaidaliashb")
        XCTAssertEqual(ObsidianRender.wikiTarget("Acme/Paris\\Sud"), "Acme-Paris-Sud")
        XCTAssertEqual(ObsidianRender.wikiTarget("  [[]]  "), "")
    }
    func testParticipantLinksAreSanitized() {
        let m = ObsidianMeeting(plaudID: "f_2", title: "t", date: nil, durationMs: nil, summary: nil, notes: [],
                                speakerLabels: ["Jean|Luc", "Acme/RH", "[[]]"], segments: [])
        let head = ObsidianRender.noteHead(m, people: table, aliases: [], transcriptBase: "b", timeZone: paris)
        XCTAssertTrue(head.contains("participants:\n  - \"[[JeanLuc]]\"\n  - \"[[Acme-RH]]\"\ntranscript:"), head)
    }
    func testTranscriptTrimsSpeakerLabels() {
        let m = ObsidianMeeting(plaudID: "f_3", title: "t", date: nil, durationMs: nil, summary: nil, notes: [],
                                speakerLabels: ["Rami B."],
                                segments: [ObsidianSegment(startMs: 0, speaker: " Rami B. ", text: "a"),
                                           ObsidianSegment(startMs: 1000, speaker: "Rami B.\n", text: "b"),
                                           ObsidianSegment(startMs: 2000, speaker: "  ", text: "c")])
        let t = ObsidianRender.transcript(m, people: table, meetingBase: "x")
        XCTAssertTrue(t.contains("**[00:00] Rami** — a b\n\n**[00:02] ?** — c\n"), t)
    }
}
