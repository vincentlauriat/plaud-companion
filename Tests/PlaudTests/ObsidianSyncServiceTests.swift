import XCTest

/// Simulates iCloud-offloaded (dataless) and unreadable files, keyed by file name (the service
/// sees canonical `/private/var/...` paths, the tests `/var/...`).
final class FakeDisk: @unchecked Sendable {
    private let lock = NSLock()
    private var evicted: Set<String> = []
    private var unreadable: Set<String> = []
    private var fullReadFails: Set<String> = []
    private(set) var readsOfEvicted: [String] = []

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    func evict(_ url: URL) { locked { _ = evicted.insert(url.lastPathComponent) } }
    func download(_ url: URL) { locked { _ = evicted.remove(url.lastPathComponent) } }
    /// Every read of this file throws.
    func breakReads(_ url: URL) { locked { _ = unreadable.insert(url.lastPathComponent) } }
    /// The front matter can be read, the whole file cannot.
    func breakFullRead(_ url: URL) { locked { _ = fullReadFails.insert(url.lastPathComponent) } }

    func isEvicted(_ url: URL) -> Bool {
        locked { evicted.contains(url.lastPathComponent) } || ObsidianVault.isEvicted(url)
    }

    private func check(_ url: URL, full: Bool) throws {
        let name = url.lastPathComponent
        let fails: Bool = locked {
            if evicted.contains(name) { readsOfEvicted.append(name); return true }
            return unreadable.contains(name) || (full && fullReadFails.contains(name))
        }
        if fails { throw CocoaError(.fileReadUnknown) }
    }

    func readHead(_ url: URL) throws -> Data {
        try check(url, full: false)
        return try ObsidianVault.readHead(url)
    }

    func readFile(_ url: URL) throws -> Data {
        try check(url, full: true)
        return try Data(contentsOf: url)
    }
}

final class ObsidianSyncServiceTests: XCTestCase {
    private var root: URL!
    private var vault: URL!
    private var store: ObsidianSyncStore!
    private var service: ObsidianSyncService!
    private var disk: FakeDisk!
    private let tz = TimeZone(identifier: "Europe/Paris")!
    private let fm = FileManager.default

    /// 2026-11-30T16:00:59Z → 17:00 in Paris.
    private let date = Date(timeIntervalSince1970: 1_796_054_459)

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        vault = root.appendingPathComponent("Vault")
        try fm.createDirectory(at: vault, withIntermediateDirectories: true)
        store = ObsidianSyncStore(fileURL: root.appendingPathComponent("state/obsidian-sync.json"))
        let disk = FakeDisk()
        self.disk = disk
        service = ObsidianSyncService(store: store, timeZone: tz,
                                      isEvicted: { disk.isEvicted($0) },
                                      readHead: { try disk.readHead($0) },
                                      readFile: { try disk.readFile($0) })
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    // MARK: helpers

    private func meeting(id: String = "f_1", title: String = "Point projet",
                         summary: String = "Résumé initial",
                         labels: [String] = ["Rami B.", "Vincent"]) -> ObsidianMeeting {
        ObsidianMeeting(
            plaudID: id, title: title, date: date, durationMs: 42 * 60_000, summary: summary,
            notes: [(title: "Actions", markdown: "- relancer")],
            speakerLabels: labels,
            segments: [ObsidianSegment(startMs: 0, speaker: "Rami B.", text: "Bonjour"),
                       ObsidianSegment(startMs: 4_000, speaker: "Vincent", text: "Salut")])
    }

    @discardableResult
    private func sync(_ meetings: [ObsidianMeeting], subfolder: String = "Réunions") async -> SyncReport {
        await service.sync(meetings: meetings, vault: vault, subfolder: subfolder, progress: { _, _ in })
    }

    private var yearDir: URL { vault.appendingPathComponent("Réunions/2026") }
    private var noteURL: URL { yearDir.appendingPathComponent("2026-11-30 — Point projet.md") }
    private var transcriptURL: URL {
        yearDir.appendingPathComponent("2026-11-30 — Point projet (transcription).md")
    }
    private var peopleURL: URL { vault.appendingPathComponent("Réunions/_personnes.md") }

    private func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    private func identity(_ url: URL) throws -> (Date?, Int?) {
        let a = try fm.attributesOfItem(atPath: url.path)
        return (a[.modificationDate] as? Date, (a[.systemFileNumber] as? NSNumber)?.intValue)
    }

    private func allFiles() -> [String] {
        let walker = fm.enumerator(at: vault, includingPropertiesForKeys: nil)!
        return walker.compactMap { ($0 as? URL)?.standardizedFileURL.path }
            .filter { !$0.hasSuffix("/") }
            .sorted()
    }

    // MARK: brief tests

    func testCreateThenSkip() async throws {
        let first = await sync([meeting()])
        XCTAssertEqual(first.created, 1)
        XCTAssertEqual(first.failed, 0, "\(first.errors)")
        XCTAssertTrue(fm.fileExists(atPath: noteURL.path))
        XCTAssertTrue(fm.fileExists(atPath: transcriptURL.path))
        XCTAssertEqual(try read(peopleURL), ObsidianPeople.seed)
        let note = try read(noteURL)
        XCTAssertTrue(note.hasSuffix(ObsidianRender.marker + "\n" + ObsidianRender.userTail))
        XCTAssertFalse(note.contains("aliases:"))
        XCTAssertTrue(note.contains("transcript: \"[[2026-11-30 — Point projet (transcription)]]\""))
        XCTAssertTrue(try read(transcriptURL).contains("meeting: \"[[2026-11-30 — Point projet]]\""))

        let before = try (identity(noteURL), identity(transcriptURL), identity(peopleURL))
        let second = await sync([meeting()])
        XCTAssertEqual(second.skipped, 1)
        XCTAssertEqual(second.created + second.updated + second.failed, 0)
        let after = try (identity(noteURL), identity(transcriptURL), identity(peopleURL))
        XCTAssertEqual(before.0.0, after.0.0); XCTAssertEqual(before.0.1, after.0.1)
        XCTAssertEqual(before.1.0, after.1.0); XCTAssertEqual(before.1.1, after.1.1)
        XCTAssertEqual(before.2.0, after.2.0); XCTAssertEqual(before.2.1, after.2.1)
    }

    func testUpdatePreservesUserNotes() async throws {
        await sync([meeting()])
        let handle = try FileHandle(forWritingTo: noteURL)
        try handle.seekToEnd(); try handle.write(contentsOf: Data("perso\n".utf8)); try handle.close()
        let transcriptBefore = try identity(transcriptURL)

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.updated, 1, "\(report.errors)")
        let note = try read(noteURL)
        XCTAssertTrue(note.hasSuffix("## Mes notes\n\nperso\n"))
        XCTAssertTrue(note.contains("Nouveau résumé"))
        XCTAssertFalse(note.contains("Résumé initial"))
        // Transcript content unchanged → not rewritten.
        let transcriptAfter = try identity(transcriptURL)
        XCTAssertEqual(transcriptBefore.1, transcriptAfter.1)
    }

    func testMissingMarkerIsConflict() async throws {
        await sync([meeting()])
        let stripped = try read(noteURL).replacingOccurrences(of: ObsidianRender.marker + "\n", with: "")
        try stripped.write(to: noteURL, atomically: true, encoding: .utf8)
        let transcript = try read(transcriptURL)

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.failed, 1)
        XCTAssertEqual(report.errors, ["2026-11-30 — Point projet.md: marqueur absent, note non modifiée"])
        XCTAssertEqual(try read(noteURL), stripped)
        XCTAssertEqual(try read(transcriptURL), transcript)
    }

    func testReadoptMovedNoteAfterReset() async throws {
        await sync([meeting()])
        let archive = vault.appendingPathComponent("Archive")
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        let movedNote = archive.appendingPathComponent(noteURL.lastPathComponent)
        let movedTranscript = archive.appendingPathComponent(transcriptURL.lastPathComponent)
        try fm.moveItem(at: noteURL, to: movedNote)
        try fm.moveItem(at: transcriptURL, to: movedTranscript)
        await store.reset()

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.updated, 1, "\(report.errors)")
        XCTAssertTrue(try read(movedNote).contains("Nouveau résumé"))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: yearDir.path), [])
        let record = await store.record(for: "f_1")
        XCTAssertEqual(record?.notePath, "Archive/2026-11-30 — Point projet.md")
        XCTAssertEqual(record?.transcriptPath, "Archive/2026-11-30 — Point projet (transcription).md")

        let again = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(again.skipped, 1)
    }

    func testSameDaySameTitle() async throws {
        let meetings = [meeting(id: "f_1", title: "Point"), meeting(id: "f_2", title: "Point")]
        let first = await sync(meetings)
        XCTAssertEqual(first.created, 2, "\(first.errors)")
        let names = Set(try fm.contentsOfDirectory(atPath: yearDir.path))
        XCTAssertEqual(names, ["2026-11-30 — Point.md", "2026-11-30 — Point (transcription).md",
                               "2026-11-30 — Point (2).md", "2026-11-30 — Point (2) (transcription).md"])
        XCTAssertTrue(try read(yearDir.appendingPathComponent("2026-11-30 — Point (2).md")).contains("plaud_id: \"f_2\""))

        let second = await sync(meetings)
        XCTAssertEqual(second.skipped, 2, "\(second.errors)")
    }

    func testPeopleTableEditRewrites() async throws {
        await sync([meeting()])
        let edited = ObsidianPeople.seed + "- Rami B. → R. Bensaid\n"
        try edited.write(to: peopleURL, atomically: true, encoding: .utf8)

        let report = await sync([meeting()])
        XCTAssertEqual(report.updated, 1, "\(report.errors)")
        XCTAssertTrue(try read(noteURL).contains("[[R. Bensaid]]"))
        XCTAssertTrue(try read(transcriptURL).contains("R. Bensaid"))
        XCTAssertEqual(try read(peopleURL), edited)
    }

    func testTitleChangeKeepsFileName() async throws {
        await sync([meeting()])
        let report = await sync([meeting(title: "Point projet Rami")])
        XCTAssertEqual(report.updated, 1, "\(report.errors)")
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: yearDir.path)),
                       [noteURL.lastPathComponent, transcriptURL.lastPathComponent])
        let note = try read(noteURL)
        XCTAssertTrue(note.contains("aliases: [\"Point projet Rami\"]\n"))
        XCTAssertTrue(note.contains("\n# Point projet Rami\n"))

        let again = await sync([meeting(title: "Point projet Rami")])
        XCTAssertEqual(again.skipped, 1)
    }

    // MARK: controller rulings

    func testMissingVaultFailsWithoutWriting() async throws {
        try fm.removeItem(at: vault)
        let report = await sync([meeting(id: "f_1"), meeting(id: "f_2")])
        XCTAssertEqual(report.failed, 2)
        XCTAssertEqual(report.errors.count, 1)
        XCTAssertFalse(fm.fileExists(atPath: vault.path))
    }

    func testVaultThatIsAFileFails() async throws {
        try fm.removeItem(at: vault)
        try "x".write(to: vault, atomically: true, encoding: .utf8)
        let report = await sync([meeting()])
        XCTAssertEqual(report.failed, 1)
        XCTAssertEqual(report.errors.count, 1)
    }

    func testSubfolderEscapingVaultFails() async throws {
        let report = await sync([meeting()], subfolder: "../Ailleurs")
        XCTAssertEqual(report.failed, 1)
        XCTAssertEqual(report.errors.count, 1)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("Ailleurs").path))
        XCTAssertEqual(allFiles(), [])
    }

    func testEmptySubfolderUsesVaultRoot() async throws {
        let report = await sync([meeting()], subfolder: "")
        XCTAssertEqual(report.created, 1, "\(report.errors)")
        XCTAssertTrue(fm.fileExists(atPath: vault.appendingPathComponent("_personnes.md").path))
        XCTAssertTrue(fm.fileExists(atPath: vault.appendingPathComponent("2026/2026-11-30 — Point projet.md").path))
    }

    // MARK: iCloud eviction (dataless files keep their real name) and unreadable files

    private let deferredNotice = "1 note(s) iCloud en cours de téléchargement : création différée"

    private func names(_ dir: URL) throws -> Set<String> { Set(try fm.contentsOfDirectory(atPath: dir.path)) }

    @discardableResult
    private func write(_ url: URL, _ content: String) throws -> URL {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// (i) A state-known note offloaded by iCloud: skipped, nothing written, no `(2)`.
    func testDatalessStateNoteIsSkippedWithoutWrite() async throws {
        await sync([meeting()])
        let note = try read(noteURL), transcript = try read(transcriptURL)
        disk.evict(noteURL)

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.skipped, 1, "\(report.errors)")
        XCTAssertEqual(report.created + report.updated + report.failed, 0)
        XCTAssertEqual(report.errors, [])
        XCTAssertEqual(try names(yearDir), [noteURL.lastPathComponent, transcriptURL.lastPathComponent])
        XCTAssertEqual(try read(noteURL), note)
        XCTAssertEqual(try read(transcriptURL), transcript)
        XCTAssertEqual(disk.readsOfEvicted, [])

        disk.download(noteURL)
        let again = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(again.updated, 1, "\(again.errors)")
        XCTAssertTrue(try read(noteURL).contains("Nouveau résumé"))
    }

    /// The state transcript offloaded: the note is not touched either.
    func testDatalessStateTranscriptIsSkipped() async throws {
        await sync([meeting()])
        let note = try read(noteURL)
        let noteBefore = try identity(noteURL)
        disk.evict(transcriptURL)

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.skipped, 1, "\(report.errors)")
        XCTAssertEqual(try read(noteURL), note)
        XCTAssertEqual(try identity(noteURL).1, noteBefore.1)
        XCTAssertEqual(disk.readsOfEvicted, [])
    }

    /// (ii) An offloaded file of unknown identity (state reset): no creation this pass, the
    /// deferral notice comes first in the errors, ahead of a meeting that failed.
    func testUnknownDatalessFileDefersCreationWithNoticeFirst() async throws {
        let other = meeting(id: "f_x", title: "Autre")
        await sync([meeting(), other])
        let archive = vault.appendingPathComponent("Archive")
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        let movedNote = archive.appendingPathComponent(noteURL.lastPathComponent)
        try fm.moveItem(at: noteURL, to: movedNote)
        disk.evict(movedNote)
        let otherNote = yearDir.appendingPathComponent("2026-11-30 — Autre.md")
        disk.breakFullRead(otherNote)
        await store.reset()
        let before = try names(yearDir)

        let report = await sync([meeting(summary: "Nouveau résumé"), meeting(id: "f_new", title: "Nouveau"),
                                 meeting(id: "f_x", title: "Autre", summary: "Résumé X2")])
        XCTAssertEqual(report.created + report.updated, 0, "\(report.errors)")
        XCTAssertEqual(report.skipped, 3)
        XCTAssertEqual(report.failed, 0)
        XCTAssertEqual(report.errors, [deferredNotice, "2026-11-30 — Autre.md : lecture impossible"])
        XCTAssertEqual(try names(yearDir), before)
        XCTAssertEqual(disk.readsOfEvicted, [])

        // Downloaded: re-adopted where it is, the new meeting is created.
        disk.download(movedNote)
        let after = await sync([meeting(summary: "Nouveau résumé"), meeting(id: "f_new", title: "Nouveau")])
        XCTAssertEqual(after.updated, 1, "\(after.errors)")
        XCTAssertEqual(after.created, 1)
        XCTAssertTrue(try read(movedNote).contains("Nouveau résumé"))
        XCTAssertFalse(fm.fileExists(atPath: noteURL.path))
    }

    /// Offloaded vault notes that do not carry the app's naming pattern never block creation.
    func testUnknownDatalessForeignNoteDoesNotDeferCreation() async throws {
        let ideas = try write(vault.appendingPathComponent("Idées.md"), "---\ntype: meeting\nplaud_id: \"f_1\"\n---\n")
        let unreadable = try write(vault.appendingPathComponent("Karakeep/lien.md"), "x")
        disk.evict(ideas)
        disk.breakReads(unreadable)

        let report = await sync([meeting()])
        XCTAssertEqual(report.created, 1, "\(report.errors)")
        XCTAssertEqual(report.errors, [])
        XCTAssertEqual(disk.readsOfEvicted, [])
    }

    func testUnknownDatalessPlaudNamedFileDefersCreation() async throws {
        let other = try write(vault.appendingPathComponent("Archive/2026-12-10 — X.md"), "x")
        disk.evict(other)

        let report = await sync([meeting()])
        XCTAssertEqual(report.created, 0)
        XCTAssertEqual(report.skipped, 1)
        XCTAssertEqual(report.errors, [deferredNotice])
        XCTAssertFalse(fm.fileExists(atPath: yearDir.path))
    }

    func testPlaudNamePattern() {
        let ok = ["2026-12-10 — X.md", "2026-12-10 — X (transcription).md", "2026-12-10 — X (2).md",
                  "2026-12-10 — X (2) (transcription).md"]
        let no = ["Idées.md", "2026-12-10 - X.md", "2026-12-10 — X.txt", "x 2026-12-10 — X.md"]
        for n in ok { XCTAssertTrue(ObsidianSyncService.hasPlaudName(URL(fileURLWithPath: "/v/\(n)")), n) }
        for n in no { XCTAssertFalse(ObsidianSyncService.hasPlaudName(URL(fileURLWithPath: "/v/\(n)")), n) }
    }

    /// (iii) An offloaded note whose path is in the state is identified from the state: it does not
    /// block other creations, is not re-merged while offloaded, and is never duplicated.
    func testDatalessNoteKnownByStateDoesNotBlockCreation() async throws {
        await sync([meeting()])
        let archive = vault.appendingPathComponent("Archive")
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        let movedNote = archive.appendingPathComponent(noteURL.lastPathComponent)
        try fm.moveItem(at: noteURL, to: movedNote)
        let readopted = await sync([meeting()])  // state now points to Archive/
        XCTAssertEqual(readopted.skipped, 1, "\(readopted.errors)")
        let recorded = await store.record(for: "f_1")
        XCTAssertEqual(recorded?.notePath, "Archive/2026-11-30 — Point projet.md")
        let moved = try read(movedNote)
        disk.evict(movedNote)

        let report = await sync([meeting(summary: "Nouveau résumé"), meeting(id: "f_new", title: "Nouveau")])
        XCTAssertEqual(report.created, 1, "\(report.errors)")
        XCTAssertEqual(report.skipped, 1)
        XCTAssertEqual(report.errors, [])
        XCTAssertEqual(try read(movedNote), moved)
        XCTAssertEqual(try names(yearDir), [transcriptURL.lastPathComponent, "2026-11-30 — Nouveau.md",
                                            "2026-11-30 — Nouveau (transcription).md"])
        XCTAssertEqual(disk.readsOfEvicted, [])
    }

    /// (iv) An existing note that cannot be read: error, nothing created or written; after a state
    /// reset its identity is unknown, so creation is deferred rather than duplicating it.
    func testUnreadableNoteIsNeverDuplicated() async throws {
        await sync([meeting()])
        let note = try read(noteURL), transcript = try read(transcriptURL)
        disk.breakReads(noteURL)

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.skipped, 1)
        XCTAssertEqual(report.created + report.updated + report.failed, 0)
        XCTAssertEqual(report.errors, ["2026-11-30 — Point projet.md : lecture impossible"])
        XCTAssertEqual(try names(yearDir), [noteURL.lastPathComponent, transcriptURL.lastPathComponent])
        XCTAssertEqual(try read(noteURL), note)
        XCTAssertEqual(try read(transcriptURL), transcript)

        await store.reset()
        let reset = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(reset.created + reset.updated + reset.failed, 0, "\(reset.errors)")
        XCTAssertEqual(reset.skipped, 1)
        XCTAssertEqual(reset.errors,
                       ["1 fichier(s) illisible(s) dans le coffre (2026-11-30 — Point projet.md) : création différée"])
        XCTAssertEqual(try names(yearDir), [noteURL.lastPathComponent, transcriptURL.lastPathComponent])
    }

    /// The note is readable but its moved transcript is offloaded and unknown (state reset): no new
    /// transcript is written next to the note while creation is deferred.
    func testUnknownDatalessTranscriptDefersTranscriptCreation() async throws {
        await sync([meeting()])
        let archive = vault.appendingPathComponent("Archive")
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        // Renamed on the move (FakeDisk keys eviction by file name), still Plaud-named.
        let movedTranscript = archive.appendingPathComponent("2026-11-30 — Point projet (transcription) (2).md")
        try fm.moveItem(at: transcriptURL, to: movedTranscript)
        disk.evict(movedTranscript)
        await store.reset()
        let note = try read(noteURL)

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.skipped, 1, "\(report.errors)")
        XCTAssertEqual(report.created + report.updated + report.failed, 0)
        XCTAssertEqual(report.errors, [deferredNotice])
        XCTAssertEqual(try names(yearDir), [noteURL.lastPathComponent])
        XCTAssertEqual(try read(noteURL), note)
        XCTAssertEqual(disk.readsOfEvicted, [])
    }

    /// A transcript that exists but cannot be read is not overwritten, and the note is not written either.
    func testUnreadableTranscriptBlocksAllWrites() async throws {
        await sync([meeting()])
        let note = try read(noteURL), transcript = try read(transcriptURL)
        disk.breakFullRead(transcriptURL)

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.skipped, 1)
        XCTAssertEqual(report.created + report.updated + report.failed, 0)
        XCTAssertEqual(report.errors, ["2026-11-30 — Point projet (transcription).md : lecture impossible"])
        XCTAssertEqual(try read(noteURL), note)
        XCTAssertEqual(try read(transcriptURL), transcript)
    }

    /// An offloaded `(2)` transcript candidate has unknown identity: skip rather than pick `(3)`.
    func testDatalessTranscriptCandidateIsSkipped() async throws {
        await sync([meeting()])
        try fm.removeItem(at: transcriptURL)
        try "---\ntype: transcript\nplaud_id: \"f_other\"\n---\n".write(to: transcriptURL, atomically: true, encoding: .utf8)
        let second = yearDir.appendingPathComponent("2026-11-30 — Point projet (transcription) (2).md")
        try "x".write(to: second, atomically: true, encoding: .utf8)
        disk.evict(second)
        await store.reset()

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.skipped, 1, "\(report.errors)")
        XCTAssertEqual(report.created + report.updated + report.failed, 0)
        XCTAssertFalse(try read(noteURL).contains("Nouveau résumé"))
        XCTAssertEqual(disk.readsOfEvicted, [])
    }

    /// An unreadable `(2)` transcript candidate may be ours: error, no `(3)` created.
    func testUnreadableTranscriptCandidateIsNotSkippedOver() async throws {
        await sync([meeting()])
        try fm.removeItem(at: transcriptURL)
        try "---\ntype: transcript\nplaud_id: \"f_other\"\n---\n".write(to: transcriptURL, atomically: true, encoding: .utf8)
        let second = yearDir.appendingPathComponent("2026-11-30 — Point projet (transcription) (2).md")
        try "x".write(to: second, atomically: true, encoding: .utf8)
        disk.breakReads(second)
        await store.reset()
        let before = try names(yearDir)

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.skipped, 1)
        XCTAssertEqual(report.created + report.updated + report.failed, 0)
        XCTAssertEqual(report.errors, ["2026-11-30 — Point projet (transcription) (2).md : lecture impossible"])
        XCTAssertEqual(try names(yearDir), before)
        XCTAssertFalse(try read(noteURL).contains("Nouveau résumé"))
    }

    func testDatalessPeopleTableAbortsWithoutRewriting() async throws {
        let folder = vault.appendingPathComponent("Réunions")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try ObsidianPeople.seed.write(to: peopleURL, atomically: true, encoding: .utf8)
        disk.evict(peopleURL)

        let report = await sync([meeting()])
        XCTAssertEqual(report.failed, 1)
        XCTAssertEqual(report.errors.count, 1)
        XCTAssertFalse(fm.fileExists(atPath: yearDir.path))
        XCTAssertEqual(disk.readsOfEvicted, [])
    }

    // Legacy `.<name>.icloud` placeholders (older systems): the real file is absent.

    func testPlaceholderInYearDirDefersCreation() async throws {
        try fm.createDirectory(at: yearDir, withIntermediateDirectories: true)
        let placeholder = yearDir.appendingPathComponent(".\(noteURL.lastPathComponent).icloud")
        try "".write(to: placeholder, atomically: true, encoding: .utf8)

        let report = await sync([meeting()])
        XCTAssertEqual(report.skipped, 1)
        XCTAssertEqual(report.created, 0)
        XCTAssertEqual(report.errors, [deferredNotice])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: yearDir.path), [placeholder.lastPathComponent])
    }

    func testPlaceholderStateNoteIsSkipped() async throws {
        await sync([meeting()])
        let placeholder = yearDir.appendingPathComponent(".\(noteURL.lastPathComponent).icloud")
        try fm.moveItem(at: noteURL, to: placeholder)

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.skipped, 1, "\(report.errors)")
        XCTAssertEqual(report.errors, [])
        XCTAssertEqual(try names(yearDir), [placeholder.lastPathComponent, transcriptURL.lastPathComponent])
    }

    func testForeignFileAtRecordedPathIsNotOverwritten() async throws {
        let a = meeting(id: "f_a", title: "Point")
        let b = meeting(id: "f_b", title: "Point", summary: "Résumé B")
        await sync([a])
        let projets = vault.appendingPathComponent("Projets")
        try fm.createDirectory(at: projets, withIntermediateDirectories: true)
        let freedNote = yearDir.appendingPathComponent("2026-11-30 — Point.md")
        let freedTranscript = yearDir.appendingPathComponent("2026-11-30 — Point (transcription).md")
        let movedNote = projets.appendingPathComponent(freedNote.lastPathComponent)
        try fm.moveItem(at: freedNote, to: movedNote)
        try fm.moveItem(at: freedTranscript, to: projets.appendingPathComponent(freedTranscript.lastPathComponent))

        let createdB = await sync([b])
        XCTAssertEqual(createdB.created, 1, "\(createdB.errors)")
        XCTAssertTrue(try read(freedNote).contains("plaud_id: \"f_b\""))
        let bNote = try read(freedNote), bTranscript = try read(freedTranscript)
        let bIDs = try (identity(freedNote).1, identity(freedTranscript).1)

        let report = await sync([meeting(id: "f_a", title: "Point", summary: "Résumé A2")])
        XCTAssertEqual(report.updated, 1, "\(report.errors)")
        XCTAssertTrue(try read(movedNote).contains("Résumé A2"))
        XCTAssertEqual(try read(freedNote), bNote)
        XCTAssertEqual(try read(freedTranscript), bTranscript)
        XCTAssertEqual(try identity(freedNote).1, bIDs.0)
        XCTAssertEqual(try identity(freedTranscript).1, bIDs.1)
        let record = await store.record(for: "f_a")
        XCTAssertEqual(record?.notePath, "Projets/2026-11-30 — Point.md")
    }

    func testForeignFileAtDefaultTranscriptNameIsKept() async throws {
        await sync([meeting()])
        try fm.removeItem(at: transcriptURL)
        let foreign = "---\ntype: transcript\nplaud_id: \"f_other\"\n---\n\nautre\n"
        try foreign.write(to: transcriptURL, atomically: true, encoding: .utf8)
        await store.reset()

        let report = await sync([meeting(summary: "Nouveau résumé")])
        XCTAssertEqual(report.updated, 1, "\(report.errors)")
        XCTAssertEqual(try read(transcriptURL), foreign)
        let second = yearDir.appendingPathComponent("2026-11-30 — Point projet (transcription) (2).md")
        XCTAssertTrue(try read(second).contains("plaud_id: \"f_1\""))
        XCTAssertTrue(try read(noteURL).contains("transcript: \"[[2026-11-30 — Point projet (transcription) (2)]]\""))
    }

    func testConcurrentSyncsCreateOneNote() async throws {
        async let r1 = service.sync(meetings: [meeting()], vault: vault, subfolder: "Réunions") { _, _ in }
        async let r2 = service.sync(meetings: [meeting()], vault: vault, subfolder: "Réunions") { _, _ in }
        let (a, b) = await (r1, r2)
        XCTAssertEqual(a.created + b.created, 1)
        XCTAssertEqual(a.skipped + b.skipped, 1)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: yearDir.path)),
                       [noteURL.lastPathComponent, transcriptURL.lastPathComponent])
    }

    func testSymlinkedSubfolderOutsideVaultFails() async throws {
        let outside = root.appendingPathComponent("Outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: vault.appendingPathComponent("Réunions"), withDestinationURL: outside)

        let report = await sync([meeting()])
        XCTAssertEqual(report.failed, 1)
        XCTAssertEqual(report.errors.count, 1)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: outside.path), [])
    }

    func testEvictedPeopleTableAbortsWithoutSeeding() async throws {
        let folder = vault.appendingPathComponent("Réunions")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try "".write(to: folder.appendingPathComponent("._personnes.md.icloud"), atomically: true, encoding: .utf8)

        let report = await sync([meeting()])
        XCTAssertEqual(report.failed, 1)
        XCTAssertEqual(report.errors.count, 1)
        XCTAssertFalse(fm.fileExists(atPath: peopleURL.path))
        XCTAssertFalse(fm.fileExists(atPath: yearDir.path))
    }

    func testExistingPeopleTableIsNotRewritten() async throws {
        let folder = vault.appendingPathComponent("Réunions")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let custom = "- moi: V\n- Rami B. → Rami\n"
        try custom.write(to: peopleURL, atomically: true, encoding: .utf8)

        let report = await sync([meeting()])
        XCTAssertEqual(report.created, 1, "\(report.errors)")
        XCTAssertEqual(try read(peopleURL), custom)
        XCTAssertTrue(try read(noteURL).contains("[[Rami]]"))
    }

    func testDeletedTranscriptIsRecreated() async throws {
        await sync([meeting()])
        try fm.removeItem(at: transcriptURL)
        let noteBefore = try identity(noteURL)

        let report = await sync([meeting()])
        XCTAssertEqual(report.updated, 1, "\(report.errors)")
        XCTAssertTrue(fm.fileExists(atPath: transcriptURL.path))
        XCTAssertEqual(try identity(noteURL).1, noteBefore.1)
    }

    func testProgressReportsEachMeeting() async throws {
        final class Box: @unchecked Sendable { var calls: [(Int, Int)] = []; let lock = NSLock() }
        let box = Box()
        _ = await service.sync(meetings: [meeting(id: "f_1"), meeting(id: "f_2", title: "Autre")],
                               vault: vault, subfolder: "Réunions") { i, n in
            box.lock.lock(); box.calls.append((i, n)); box.lock.unlock()
        }
        XCTAssertEqual(box.calls.map { $0.0 }, [1, 2])
        XCTAssertEqual(box.calls.map { $0.1 }, [2, 2])
    }

    func testWriteInsideVaultRefusesEscapes() throws {
        let dir = vault.appendingPathComponent("Réunions/_attachments")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try ObsidianSyncService.writeInsideVault(Data("img".utf8), to: dir.appendingPathComponent("a.png"), vault: vault)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("a.png")), Data("img".utf8))

        XCTAssertThrowsError(try ObsidianSyncService.writeInsideVault(
            Data(), to: vault.appendingPathComponent("../escape.png"), vault: vault))
        let outside = root.appendingPathComponent("Outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("link"), withDestinationURL: outside)
        XCTAssertThrowsError(try ObsidianSyncService.writeInsideVault(
            Data(), to: dir.appendingPathComponent("link/b.png"), vault: vault))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: outside.path), [])
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("escape.png").path))
    }

    func testMergeReportsKeepsDeferralNoticesFirstAndDedupes() {
        var a = SyncReport(); a.created = 1; a.failed = 1
        a.errors = [deferredNotice, "x.md : lecture impossible"]
        var b = SyncReport(); b.updated = 2; b.skipped = 3; b.failed = 1
        b.errors = ["2 note(s) iCloud en cours de téléchargement : création différée",
                    "1 fichier(s) illisible(s) dans le coffre (y.md) : création différée",
                    "x.md : lecture impossible", "z.md : lecture impossible"]
        let m = ObsidianSyncService.merge(a, b)
        XCTAssertEqual([m.created, m.updated, m.skipped, m.failed], [1, 2, 3, 2])
        XCTAssertEqual(m.errors, [deferredNotice,
                                  "1 fichier(s) illisible(s) dans le coffre (y.md) : création différée",
                                  "x.md : lecture impossible", "z.md : lecture impossible"])
    }
}
