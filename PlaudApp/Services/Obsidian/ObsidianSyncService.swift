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

    init(store: ObsidianSyncStore, timeZone: TimeZone = .current) {
        self.store = store
        self.timeZone = timeZone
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
        /// Evicted Markdown files exist somewhere: one of them may be a note we would duplicate.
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
        return await run(meetings: meetings, vault: vault, subfolder: subfolder, progress: progress)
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
        var evictedCount = 0
        do {
            let lexical = root.appendingPathComponent(subfolder, isDirectory: true)
            guard let folder = canonical(lexical) else { throw SyncError.outsideVault(lexical.path) }
            try ensureInside(folder, root: root, allowRoot: true)  // "" = vault root
            let people = try loadPeople(in: folder, root: root)
            let scan = ObsidianVault.scan(root)
            for placeholder in scan.placeholders {
                let name = String(placeholder.lastPathComponent.dropFirst().dropLast(".icloud".count))
                try? fm.startDownloadingUbiquitousItem(
                    at: placeholder.deletingLastPathComponent().appendingPathComponent(name))
            }
            ctx = Context(root: root, folder: folder, people: people, index: scan.index,
                          deferCreation: !scan.placeholders.isEmpty)
            evictedCount = scan.placeholders.count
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
            } catch {
                report.failed += 1
                report.errors.append(error.localizedDescription)
            }
            progress(i + 1, meetings.count)
        }
        if deferred > 0 {
            report.errors.append("\(evictedCount) note(s) iCloud en cours de téléchargement : création différée")
        }
        return report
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
        let indexed = ctx.index[m.plaudID]
        let note: URL?
        if let stateNote, isOurs(stateNote, m, type: "meeting") {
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
        if let stateTranscript, isOurs(stateTranscript, m, type: "transcript") {
            transcript = stateTranscript
        } else if let t = indexed?.transcript {
            transcript = t
        } else if let t = freeTranscriptURL(nextTo: note, m) {
            transcript = t
        } else {
            return .skipped  // the default transcript name is evicted: download requested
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

        guard let existing = try? String(contentsOf: note, encoding: .utf8) else {
            throw SyncError.unreadable(note.lastPathComponent)
        }
        guard let merged = ObsidianRender.merge(newHead: plan.head, existing: existing) else {
            throw ConflictError(fileName: note.lastPathComponent)
        }

        var wrote = false
        if merged != existing {
            try write(merged, to: note, root: root); wrote = true
        }
        let oldTranscript = transcriptExists ? try? String(contentsOf: transcript, encoding: .utf8) : nil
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
    /// another file. nil when the default name is an evicted placeholder (download requested).
    private func freeTranscriptURL(nextTo note: URL, _ m: ObsidianMeeting) -> URL? {
        let first = transcriptURL(nextTo: note)
        if isEvicted(first) {
            try? fm.startDownloadingUbiquitousItem(at: first)
            return nil
        }
        let stem = first.deletingPathExtension().lastPathComponent
        var n = 1
        while true {
            let url = n == 1 ? first : first.deletingLastPathComponent().appendingPathComponent("\(stem) (\(n)).md")
            let free = !fm.fileExists(atPath: url.path) && !isEvicted(url)
            if free || isOurs(url, m, type: "transcript") { return url }
            n += 1
        }
    }

    /// True when the file's front matter says it is this recording's file of this type.
    private func isOurs(_ url: URL, _ m: ObsidianMeeting, type: String) -> Bool {
        guard let id = ObsidianVault.identity(of: url) else { return false }
        return id.plaudID == m.plaudID && id.type == type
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
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw SyncError.unreadable(url.lastPathComponent)
        }
        return ObsidianPeople.parse(text)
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

    /// A subfolder setting is usable when it is relative and has no `..` component.
    static func isSafeSubfolder(_ subfolder: String) -> Bool {
        !subfolder.hasPrefix("/") && !subfolder.hasPrefix("~")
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

    /// True when the file is absent but iCloud left its `.<name>.icloud` placeholder.
    private func isEvicted(_ url: URL) -> Bool {
        guard !fm.fileExists(atPath: url.path) else { return false }
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        return fm.fileExists(atPath: placeholder.path)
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
