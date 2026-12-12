import Foundation
import CryptoKit

/// Incremental Plaud → Obsidian sync. Writes one meeting note and one transcript per recording into
/// `<vault>/<subfolder>/<YYYY>/`, re-adopts notes moved anywhere in the vault (by `plaud_id`), and
/// never touches text below `ObsidianRender.marker`, files whose content is unchanged, or `_personnes.md`
/// once it exists.
actor ObsidianSyncService {
    /// Single shared instance: its internal serialization only works across callers if they share it.
    static let shared = ObsidianSyncService(store: .shared)

    private let store: ObsidianSyncStore
    private let timeZone: TimeZone
    private let fm = FileManager.default
    /// Injectable for tests; the defaults inspect metadata / read the real disk.
    private let isEvicted: @Sendable (URL) -> Bool
    private let readHead: @Sendable (URL) throws -> Data
    private let readFile: @Sendable (URL) throws -> Data

    init(store: ObsidianSyncStore, timeZone: TimeZone = .current,
         isEvicted: @escaping @Sendable (URL) -> Bool = ObsidianVault.isEvicted,
         readHead: @escaping @Sendable (URL) throws -> Data = ObsidianVault.readHead,
         readFile: @escaping @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) }) {
        self.store = store
        self.timeZone = timeZone
        self.isEvicted = isEvicted
        self.readHead = readHead
        self.readFile = readFile
    }

    enum SyncError: LocalizedError {
        case vaultUnavailable(String)
        case outsideVault(String)
        case peopleTableEvicted
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .vaultUnavailable(let path):
                return "Coffre Obsidian introuvable ou inaccessible : \(path)"
            case .outsideVault(let path):
                return "Chemin hors du coffre Obsidian, rien n'a été écrit : \(path)"
            case .peopleTableEvicted:
                return "_personnes.md est en cours de téléchargement depuis iCloud, réessayez plus tard."
            case .unreadable(let name):
                return "\(name) : lecture impossible"
            }
        }
    }

    /// Paths and content computed for one meeting before anything is written.
    private struct Plan {
        let note: URL
        let transcript: URL
        let head: String
        let transcriptText: String
        let hash: String
    }

    /// Values fixed for one sync pass. `root` and `folder` are canonical (symlinks resolved).
    private struct Context {
        let root: URL
        let folder: URL
        let people: ObsidianPeople
        let index: ObsidianVault.Index
        /// Evicted or unreadable Plaud-named Markdown files of unknown identity exist: one of them
        /// may be a note we would duplicate, so no new note is created this pass.
        let deferCreation: Bool
    }

    private enum Outcome { case created, updated, skipped, deferred }

    // Overlapping `sync` calls run one after another (the actor alone would interleave them at awaits).
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func acquire() async {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
    }

    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    func sync(meetings: [ObsidianMeeting], vault: URL, subfolder: String,
              progress: @Sendable (Int, Int) -> Void) async -> SyncReport {
        await acquire()
        defer { release() }
        let report = await run(meetings: meetings, vault: vault, subfolder: subfolder, progress: progress)
        await store.flush()  // `run` never throws: this always runs once per call
        return report
    }

    private func run(meetings: [ObsidianMeeting], vault: URL, subfolder: String,
                     progress: @Sendable (Int, Int) -> Void) async -> SyncReport {
        var report = SyncReport()

        // Never treat a missing/denied vault as empty: that would recreate every note elsewhere.
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: vault.path, isDirectory: &isDir), isDir.boolValue,
              fm.isReadableFile(atPath: vault.path), fm.isWritableFile(atPath: vault.path),
              let root = canonical(vault) else {
            report.failed = meetings.count
            report.errors.append(SyncError.vaultUnavailable(vault.path).localizedDescription)
            return report
        }

        let ctx: Context
        var unknownEvicted = 0
        var unknownUnreadable: [URL] = []
        do {
            let lexical = root.appendingPathComponent(subfolder, isDirectory: true)
            guard let folder = canonical(lexical) else { throw SyncError.outsideVault(lexical.path) }
            try ensureInside(folder, root: root, allowRoot: true)  // "" = vault root
            let people = try loadPeople(in: folder, root: root)
            let scan = ObsidianVault.scan(root, isEvicted: isEvicted, readHead: readHead)

            // Files we cannot read get their identity from the sync state (path match, no read);
            // the others are unknown and block creation until they can be read.
            var known: [String: (id: String, isNote: Bool)] = [:]
            for r in await store.allRecords() {
                known[Self.pathKey(r.notePath)] = (r.recordingID, true)
                known[Self.pathKey(r.transcriptPath)] = (r.recordingID, false)
            }
            var index = scan.index
            let opaque = scan.evicted.map { ($0, true) } + scan.unreadable.map { ($0, false) }
            for (url, evicted) in opaque {
                if let k = known[Self.pathKey(relativePath(url, root: root))] {
                    var entry = index[k.id] ?? (note: nil, transcript: nil)
                    if k.isNote { entry.note = entry.note ?? url } else { entry.transcript = entry.transcript ?? url }
                    index[k.id] = entry
                } else if !Self.hasPlaudName(url) {
                    continue  // other notes of the vault (personal, Karakeep…) never block creation
                } else if evicted {
                    try? fm.startDownloadingUbiquitousItem(at: url)
                    unknownEvicted += 1
                } else {
                    unknownUnreadable.append(url)
                }
            }
            ctx = Context(root: root, folder: folder, people: people, index: index,
                          deferCreation: unknownEvicted > 0 || !unknownUnreadable.isEmpty)
        } catch {
            report.failed = meetings.count
            report.errors.append(error.localizedDescription)
            return report
        }

        var deferred = 0
        for (i, meeting) in meetings.enumerated() {
            do {
                switch try await syncOne(meeting, ctx) {
                case .created: report.created += 1
                case .updated: report.updated += 1
                case .skipped: report.skipped += 1
                case .deferred: report.skipped += 1; deferred += 1
                }
            } catch SyncError.unreadable(let name) {
                // Nothing was written; the meeting is retried at the next sync.
                report.skipped += 1
                report.errors.append(SyncError.unreadable(name).localizedDescription)
            } catch {
                report.failed += 1
                report.errors.append(error.localizedDescription)
            }
            progress(i + 1, meetings.count)
        }
        if deferred > 0 {
            var notices: [String] = []
            if unknownEvicted > 0 {
                notices.append("\(unknownEvicted) \(Self.evictedNotice)\(Self.deferredSuffix)")
            }
            if !unknownUnreadable.isEmpty {
                let names = unknownUnreadable.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
                notices.append("\(unknownUnreadable.count) \(Self.unreadableNotice) (\(names))\(Self.deferredSuffix)")
            }
            report.errors.insert(contentsOf: notices, at: 0)
        }
        return report
    }

    private static let plaudName = try! NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2} — .+\.md$"#)

    /// File names this app creates: `YYYY-MM-DD — <title>.md`, including ` (transcription)` and
    /// ` (N)` variants. Only such unknown files can be one of our notes.
    static func hasPlaudName(_ url: URL) -> Bool {
        let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
        return plaudName.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    private static let evictedNotice = "note(s) iCloud en cours de téléchargement"
    private static let unreadableNotice = "fichier(s) illisible(s) dans le coffre"
    private static let deferredSuffix = " : création différée"

    /// Combines the reports of successive `sync` calls (chunks): counts summed, identical errors
    /// kept once, deferral notices first and only the first one of each kind.
    static func merge(_ a: SyncReport, _ b: SyncReport) -> SyncReport {
        var out = a
        out.created += b.created
        out.updated += b.updated
        out.skipped += b.skipped
        out.failed += b.failed
        func kind(_ e: String) -> String? {
            guard e.hasSuffix(deferredSuffix) else { return nil }
            return e.contains(evictedNotice) ? evictedNotice : e.contains(unreadableNotice) ? unreadableNotice : nil
        }
        var notices = a.errors.prefix { kind($0) != nil }.count
        for e in b.errors {
            if let k = kind(e) {
                if !out.errors.prefix(notices).contains(where: { kind($0) == k }) {
                    out.errors.insert(e, at: notices); notices += 1
                }
            } else if !out.errors.contains(e) {
                out.errors.append(e)
            }
        }
        return out
    }

    // MARK: - Per meeting

    private func syncOne(_ m: ObsidianMeeting, _ ctx: Context) async throws -> Outcome {
        let root = ctx.root
        let record = await store.record(for: m.plaudID)
        let stateNote = record.map { root.appendingPathComponent($0.notePath).standardizedFileURL }
        let stateTranscript = record.map { root.appendingPathComponent($0.transcriptPath).standardizedFileURL }
        let statePaths = [stateNote, stateTranscript].compactMap { $0 }
        for url in statePaths { try ensureInside(url, root: root) }

        // An iCloud-evicted file still exists: ask for it and retry at the next sync.
        for url in statePaths where isEvicted(url) {
            try? fm.startDownloadingUbiquitousItem(at: url)
            return .skipped
        }

        // Locate: state note that is still ours → vault index → none.
        // A file that exists but cannot be read throws: never create next to it.
        let indexed = ctx.index[m.plaudID]
        let note: URL?
        if let stateNote, try isOurs(stateNote, m, type: "meeting") {
            note = stateNote
        } else {
            note = indexed?.note
        }

        // Not found (including a note the user deleted while its state record lives on) → recreate.
        guard let note else {
            if ctx.deferCreation { return .deferred }
            return try await create(m, ctx)
        }

        let transcript: URL
        if let stateTranscript, try isOurs(stateTranscript, m, type: "transcript") {
            transcript = stateTranscript
        } else if let t = indexed?.transcript {
            transcript = t
        } else if let t = try freeTranscriptURL(nextTo: note, m) {
            transcript = t
        } else {
            return .skipped  // a candidate transcript name is evicted: download requested
        }
        // A new transcript is a creation too: one of the unknown files may be the real one.
        if ctx.deferCreation, !fm.fileExists(atPath: transcript.path) { return .deferred }
        // Index entries can come from the sync state without a read: never merge into evicted files.
        for url in [note, transcript] where isEvicted(url) {
            try? fm.startDownloadingUbiquitousItem(at: url)
            return .skipped
        }
        try ensureInside(note, root: root)
        try ensureInside(transcript, root: root)

        let base = note.deletingPathExtension().lastPathComponent
        let plan = makePlan(m, note: note, transcript: transcript, people: ctx.people,
                            aliases: aliases(for: m, currentBase: base))

        let transcriptExists = fm.fileExists(atPath: transcript.path)
        if let record, record.contentHash == plan.hash, transcriptExists {
            if record.notePath != relativePath(note, root: root)
                || record.transcriptPath != relativePath(transcript, root: root) {
                await upsert(m, plan: plan, root: root)
            }
            return .skipped
        }

        // Both files are read before anything is written: a read failure leaves both untouched.
        let existing = try readText(note)
        let oldTranscript = transcriptExists ? try readText(transcript) : nil
        guard let merged = ObsidianRender.merge(newHead: plan.head, existing: existing) else {
            throw ConflictError(fileName: note.lastPathComponent)
        }

        var wrote = false
        if merged != existing {
            try write(merged, to: note, root: root); wrote = true
        }
        if oldTranscript != plan.transcriptText {
            try write(plan.transcriptText, to: transcript, root: root); wrote = true
        }
        await upsert(m, plan: plan, root: root)
        return wrote ? .updated : .skipped
    }

    private func create(_ m: ObsidianMeeting, _ ctx: Context) async throws -> Outcome {
        let base = ObsidianRender.baseName(title: m.title, date: m.date, timeZone: timeZone)
        // `baseName` starts with the local `yyyy-MM-dd` (or `0000-00-00` without a date).
        let yearDir = ctx.folder.appendingPathComponent(String(base.prefix(4)), isDirectory: true)

        var n = 1
        var note: URL
        var transcript: URL
        repeat {
            let candidate = n == 1 ? base : "\(base) (\(n))"
            note = yearDir.appendingPathComponent(candidate + ".md")
            transcript = transcriptURL(nextTo: note)
            n += 1
        } while [note, transcript].contains(where: { fm.fileExists(atPath: $0.path) || isEvicted($0) })

        try ensureInside(note, root: ctx.root)
        try ensureInside(transcript, root: ctx.root)
        let plan = makePlan(m, note: note, transcript: transcript, people: ctx.people, aliases: [])
        try fm.createDirectory(at: yearDir, withIntermediateDirectories: true)
        // Note first: if the transcript write fails, nothing is recorded and the next sync
        // re-adopts the note through the vault index and writes the transcript next to it.
        try write(plan.head + ObsidianRender.userTail, to: note, root: ctx.root)
        try write(plan.transcriptText, to: transcript, root: ctx.root)
        await upsert(m, plan: plan, root: ctx.root)
        return .created
    }

    /// `<base> (transcription).md` next to the note, or ` (2)`, ` (3)`… when that name belongs to
    /// another file. nil when a candidate is evicted (download requested): its identity is unknown.
    private func freeTranscriptURL(nextTo note: URL, _ m: ObsidianMeeting) throws -> URL? {
        let first = transcriptURL(nextTo: note)
        let stem = first.deletingPathExtension().lastPathComponent
        var n = 1
        while true {
            let url = n == 1 ? first : first.deletingLastPathComponent().appendingPathComponent("\(stem) (\(n)).md")
            if isEvicted(url) {
                try? fm.startDownloadingUbiquitousItem(at: url)
                return nil
            }
            if try !fm.fileExists(atPath: url.path) || isOurs(url, m, type: "transcript") { return url }
            n += 1
        }
    }

    /// True when the file's front matter says it is this recording's file of this type; false when
    /// the file is absent or not ours. Throws when it exists but cannot be read.
    private func isOurs(_ url: URL, _ m: ObsidianMeeting, type: String) throws -> Bool {
        guard fm.fileExists(atPath: url.path) else { return false }
        let identity: ObsidianVault.Identity
        do { identity = try ObsidianVault.identity(of: url, readHead: readHead) } catch {
            throw SyncError.unreadable(url.lastPathComponent)
        }
        return identity == .plaud(id: m.plaudID, type: type)
    }

    /// Whole file as UTF-8; any failure (I/O, invalid UTF-8) throws `unreadable`.
    private func readText(_ url: URL) throws -> String {
        guard let data = try? readFile(url), let text = String(data: data, encoding: .utf8) else {
            throw SyncError.unreadable(url.lastPathComponent)
        }
        return text
    }

    // MARK: - Helpers

    private func makePlan(_ m: ObsidianMeeting, note: URL, transcript: URL, people: ObsidianPeople,
                          aliases: [String]) -> Plan {
        let noteBase = note.deletingPathExtension().lastPathComponent
        let transcriptBase = transcript.deletingPathExtension().lastPathComponent
        let head = ObsidianRender.noteHead(m, people: people, aliases: aliases,
                                           transcriptBase: transcriptBase, timeZone: timeZone)
        let text = ObsidianRender.transcript(m, people: people, meetingBase: noteBase)
        return Plan(note: note, transcript: transcript, head: head, transcriptText: text,
                    hash: sha256(head + "\n" + text + "\n" + people.signature))
    }

    /// `[title]` once the file name no longer matches the title it would get today.
    /// A ` (N)` collision suffix is ignored, but an exact match also counts (titles ending in "(2)").
    private func aliases(for m: ObsidianMeeting, currentBase: String) -> [String] {
        let expected = ObsidianRender.baseName(title: m.title, date: m.date, timeZone: timeZone)
        let stripped = currentBase.replacingOccurrences(of: #" \(\d+\)$"#, with: "", options: .regularExpression)
        return expected == currentBase || expected == stripped ? [] : [m.title]
    }

    private func upsert(_ m: ObsidianMeeting, plan: Plan, root: URL) async {
        await store.upsert(ObsidianSyncRecord(
            recordingID: m.plaudID,
            notePath: relativePath(plan.note, root: root),
            transcriptPath: relativePath(plan.transcript, root: root),
            contentHash: plan.hash, syncedAt: Date()))
    }

    /// Creates `_personnes.md` from the seed only when absent (an evicted copy counts as present).
    private func loadPeople(in folder: URL, root: URL) throws -> ObsidianPeople {
        let url = folder.appendingPathComponent("_personnes.md")
        if isEvicted(url) {
            try? fm.startDownloadingUbiquitousItem(at: url)
            throw SyncError.peopleTableEvicted
        }
        if !fm.fileExists(atPath: url.path) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try write(ObsidianPeople.seed, to: url, root: root)
        }
        return ObsidianPeople.parse(try readText(url))
    }

    private func write(_ text: String, to url: URL, root: URL) throws {
        try ensureInside(url, root: root)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    /// The canonical path (symlinks resolved) must lie under the canonical vault root.
    private func ensureInside(_ url: URL, root: URL, allowRoot: Bool = false) throws {
        guard Self.isInside(url, root: root, allowRoot: allowRoot) else {
            throw SyncError.outsideVault(url.standardizedFileURL.path)
        }
    }

    /// True when the canonical path of `url` lies under the canonical `root`.
    static func isInside(_ url: URL, root: URL, allowRoot: Bool = false) -> Bool {
        guard let path = canonicalURL(url)?.path else { return false }
        return path.hasPrefix(root.path + "/") || (allowRoot && path == root.path)
    }

    /// Atomic write of `data` to `url`, refused when the canonical path (symlinks and `..`
    /// resolved) is not inside the canonical vault.
    static func writeInsideVault(_ data: Data, to url: URL, vault: URL) throws {
        guard let root = canonicalURL(vault), isInside(url, root: root) else {
            throw SyncError.outsideVault(url.standardizedFileURL.path)
        }
        try data.write(to: url, options: .atomic)
    }

    /// A subfolder setting is usable when it is relative (not absolute) and has no `..` component.
    static func isSafeSubfolder(_ subfolder: String) -> Bool {
        !subfolder.hasPrefix("/")
            && !subfolder.split(separator: "/", omittingEmptySubsequences: false).contains("..")
    }

    /// The `_attachments` directory for a vault/subfolder, only when it lies inside the canonical
    /// vault (symlinks and `..` resolved); nil otherwise.
    static func attachmentsDirectory(vault: URL, subfolder: String) -> URL? {
        guard isSafeSubfolder(subfolder), let root = canonicalURL(vault) else { return nil }
        let dir = root.appendingPathComponent(subfolder, isDirectory: true)
            .appendingPathComponent("_attachments", isDirectory: true)
        guard isInside(dir, root: root), let real = canonicalURL(dir) else { return nil }
        return real
    }

    private func canonical(_ url: URL) -> URL? { Self.canonicalURL(url) }

    /// `realpath` of the deepest existing ancestor, plus the not-yet-existing components.
    /// nil when a component cannot be resolved (e.g. a dangling symlink).
    static func canonicalURL(_ url: URL) -> URL? {
        var existing = url.standardizedFileURL
        var rest: [String] = []
        var st = stat()
        while lstat(existing.path, &st) != 0 {
            guard existing.path != "/" else { return nil }
            rest.insert(existing.lastPathComponent, at: 0)
            existing = existing.deletingLastPathComponent()
        }
        guard let real = realpath(existing.path, nil) else { return nil }
        defer { free(real) }
        var out = URL(fileURLWithPath: String(cString: real))
        for component in rest { out.appendPathComponent(component) }
        return out  // not `standardizedFileURL`: it may strip `/private` again
    }

    /// Vault-relative paths compared across the enumerator and the stored state, which may use
    /// different Unicode normal forms (é, —).
    private static func pathKey(_ relative: String) -> String {
        relative.precomposedStringWithCanonicalMapping
    }

    private func transcriptURL(nextTo note: URL) -> URL {
        let base = note.deletingPathExtension().lastPathComponent
        return note.deletingLastPathComponent().appendingPathComponent("\(base) (transcription).md")
    }

    private func relativePath(_ url: URL, root: URL) -> String {
        let path = canonical(url)?.path ?? url.standardizedFileURL.path
        return String(path.dropFirst(root.path.count + 1))
    }

    private func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private struct ConflictError: LocalizedError {
        let fileName: String
        var errorDescription: String? { "\(fileName): marqueur absent, note non modifiée" }
    }
}
