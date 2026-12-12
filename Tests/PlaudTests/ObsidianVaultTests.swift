import XCTest

final class ObsidianVaultTests: XCTestCase {
    private var vault: URL!

    override func setUpWithError() throws {
        vault = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: vault)
    }

    @discardableResult
    private func write(_ rel: String, _ content: String) throws -> URL {
        let url = vault.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func fm(_ type: String, _ id: String, quoted: Bool = true) -> String {
        let v = quoted ? "\"\(id)\"" : id
        return "---\ntype: \(type)\nsource: plaud\nplaud_id: \(v)\n---\n\n# Body\nplaud_id: \"zzz\"\n"
    }

    func testFindsNoteAndMovedTranscriptIgnoresOthers() throws {
        let note = try write("Réunions/2026/2026-11-30 — A.md", fm("meeting", "f_1"))
        let tr = try write("Archive/2026-11-30 — A (transcription).md", fm("transcript", "f_1"))
        try write("Autre/plain.md", "# no front matter\nplaud_id: \"f_9\"\n")
        try write("Autre/other.md", "---\ntitle: x\n---\nbody")
        try write(".obsidian/hidden.md", fm("meeting", "f_2"))
        try write(".trash/old.md", fm("meeting", "f_3"))
        try write(".hidden/x.md", fm("meeting", "f_4"))
        try write("Autre/file.txt", fm("meeting", "f_5"))

        let idx = ObsidianVault.indexPlaudIDs(in: vault)
        XCTAssertEqual(Set(idx.keys), ["f_1"])
        XCTAssertEqual(idx["f_1"]?.note?.standardizedFileURL.path, note.standardizedFileURL.path)
        XCTAssertEqual(idx["f_1"]?.transcript?.standardizedFileURL.path, tr.standardizedFileURL.path)
    }

    func testUnquotedAndCRLFAndSingleQuotes() throws {
        try write("a.md", "---\r\ntype: meeting\r\nplaud_id: f_a\r\n---\r\nbody")
        try write("b.md", "---\ntype: transcript\nplaud_id: 'f_b'\n---\n")
        let idx = ObsidianVault.indexPlaudIDs(in: vault)
        XCTAssertNotNil(idx["f_a"]?.note)
        XCTAssertNil(idx["f_a"]?.transcript)
        XCTAssertNotNil(idx["f_b"]?.transcript)
        XCTAssertNil(idx["f_b"]?.note)
    }

    func testFrontMatterMustStartOnLineOne() throws {
        try write("c.md", "\n---\ntype: meeting\nplaud_id: \"f_c\"\n---\n")
        try write("d.md", "---\ntype: meeting\nplaud_id: \"f_d\"\n")  // never closed
        XCTAssertTrue(ObsidianVault.indexPlaudIDs(in: vault).isEmpty)
    }

    func testDuplicateKeepsFirstByPath() throws {
        let first = try write("A/n.md", fm("meeting", "f_1"))
        try write("B/n.md", fm("meeting", "f_1"))
        let idx = ObsidianVault.indexPlaudIDs(in: vault)
        XCTAssertEqual(idx["f_1"]?.note?.standardizedFileURL.path, first.standardizedFileURL.path)
    }

    func testScanReportsPlaceholdersByRealNameOutsideHiddenDirs() throws {
        try write("Archive/.2026-11-30 — A.md.icloud", "")
        try write(".trash/.old.md.icloud", "")
        try write("Archive/.photo.png.icloud", "")
        try write("Archive/.hidden.md", fm("meeting", "f_h"))
        let note = try write("Réunions/n.md", fm("meeting", "f_1"))
        let scan = ObsidianVault.scan(vault)
        XCTAssertEqual(scan.evicted.map(\.lastPathComponent), ["2026-11-30 — A.md"])
        XCTAssertEqual(scan.unreadable, [])
        XCTAssertEqual(Set(scan.index.keys), ["f_1"])
        XCTAssertEqual(try ObsidianVault.identity(of: note), .plaud(id: "f_1", type: "meeting"))
    }

    func testScanNeverReadsEvictedFilesAndSeparatesUnreadable() throws {
        let evicted = try write("A/evicted.md", fm("meeting", "f_e"))
        let broken = try write("A/broken.md", fm("meeting", "f_b"))
        try write("A/ok.md", fm("meeting", "f_ok"))
        var reads: [String] = []
        let scan = ObsidianVault.scan(vault, isEvicted: { $0.lastPathComponent == "evicted.md" }, readHead: { url in
            reads.append(url.lastPathComponent)
            if url.lastPathComponent == "broken.md" { throw CocoaError(.fileReadUnknown) }
            return try ObsidianVault.readHead(url)
        })
        XCTAssertFalse(reads.contains("evicted.md"))
        XCTAssertEqual(scan.evicted.map(\.lastPathComponent), [evicted.lastPathComponent])
        XCTAssertEqual(scan.unreadable.map(\.lastPathComponent), [broken.lastPathComponent])
        XCTAssertEqual(Set(scan.index.keys), ["f_ok"])
    }

    func testIdentityDistinguishesReadFailureFromNoFrontMatter() throws {
        let plain = try write("plain.md", "# no front matter\n")
        XCTAssertEqual(try ObsidianVault.identity(of: plain), ObsidianVault.Identity.none)
        XCTAssertThrowsError(try ObsidianVault.identity(of: vault.appendingPathComponent("missing.md")))
        XCTAssertThrowsError(try ObsidianVault.identity(of: plain, readHead: { _ in throw CocoaError(.fileReadUnknown) }))
    }

    func testIsEvictedOnLocalFilesAndPlaceholders() throws {
        let local = try write("local.md", "x")
        XCTAssertFalse(ObsidianVault.isEvicted(local))
        XCTAssertFalse(ObsidianVault.isEvicted(vault.appendingPathComponent("absent.md")))
        try write(".gone.md.icloud", "")
        XCTAssertTrue(ObsidianVault.isEvicted(vault.appendingPathComponent("gone.md")))
    }

    func testMissingVaultReturnsEmpty() {
        XCTAssertTrue(ObsidianVault.indexPlaudIDs(in: vault.appendingPathComponent("nope")).isEmpty)
    }

    func testStorePersistsAcrossInstancesAndResets() async throws {
        let file = vault.appendingPathComponent("state/obsidian-sync.json")
        let rec = ObsidianSyncRecord(recordingID: "f_1", notePath: "Réunions/2026/a.md",
                                     transcriptPath: "Réunions/2026/a (transcription).md",
                                     contentHash: "abc", syncedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let s1 = ObsidianSyncStore(fileURL: file)
        let before = await s1.record(for: "f_1")
        XCTAssertNil(before)
        await s1.upsert(rec)
        let unflushed = ObsidianSyncStore(fileURL: file)
        let beforeFlush = await unflushed.record(for: "f_1")
        XCTAssertNil(beforeFlush, "upsert stays in memory until flush")
        await s1.flush()

        let s2 = ObsidianSyncStore(fileURL: file)
        let got = await s2.record(for: "f_1")
        XCTAssertEqual(got?.notePath, rec.notePath)
        XCTAssertEqual(got?.contentHash, "abc")
        XCTAssertEqual(got?.syncedAt, rec.syncedAt)

        await s2.reset()
        let afterReset = await s2.record(for: "f_1")
        XCTAssertNil(afterReset)
        let s3 = ObsidianSyncStore(fileURL: file)
        let afterReload = await s3.record(for: "f_1")
        XCTAssertNil(afterReload)
    }
}
