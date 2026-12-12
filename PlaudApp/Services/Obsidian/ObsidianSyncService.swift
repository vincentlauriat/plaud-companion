import Foundation
import CryptoKit

/// Incremental Plaud → Obsidian sync. Writes one meeting note and one transcript per recording into
/// `<vault>/<subfolder>/<YYYY>/`, re-adopts notes moved anywhere in the vault (by `plaud_id`), and
/// never touches text below `ObsidianRender.marker`, files whose content is unchanged, or `_personnes.md`
/// once it exists.
actor ObsidianSyncService {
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

    private enum Outcome { case created, updated, skipped }

    func sync(meetings: [ObsidianMeeting], vault: URL, subfolder: String,
              progress: @Sendable (Int, Int) -> Void) async -> SyncReport {
        var report = SyncReport()

        // Never treat a missing/denied vault as empty: that would recreate every note elsewhere.
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: vault.path, isDirectory: &isDir), isDir.boolValue,
              fm.isReadableFile(atPath: vault.path), fm.isWritableFile(atPath: vault.path) else {
            report.failed = meetings.count
            report.errors.append(SyncError.vaultUnavailable(vault.path).localizedDescription)
            return report
        }

        let root = vault.resolvingSymlinksInPath().standardizedFileURL
        let folder = root.appendingPathComponent(subfolder, isDirectory: true).standardizedFileURL
        let people: ObsidianPeople
        do {
            if folder.path != root.path { try ensureInside(folder, root: root) }  // "" = vault root
            people = try loadPeople(in: folder, root: root)
        } catch {
            report.failed = meetings.count
            report.errors.append(error.localizedDescription)
            return report
        }

        let index = ObsidianVault.indexPlaudIDs(in: root)

        for (i, meeting) in meetings.enumerated() {
            do {
                switch try await sync(meeting, root: root, folder: folder, people: people, index: index) {
                case .created: report.created += 1
                case .updated: report.updated += 1
                case .skipped: report.skipped += 1
                }
            } catch {
                report.failed += 1
                report.errors.append(error.localizedDescription)
            }
            progress(i + 1, meetings.count)
        }
        return report
    }

    // MARK: - Per meeting

    private func sync(_ m: ObsidianMeeting, root: URL, folder: URL, people: ObsidianPeople,
                      index: [String: (note: URL?, transcript: URL?)]) async throws -> Outcome {
        let record = await store.record(for: m.plaudID)
        let stateNote = record.map { root.appendingPathComponent($0.notePath).standardizedFileURL }
        let stateTranscript = record.map { root.appendingPathComponent($0.transcriptPath).standardizedFileURL }

        for url in [stateNote, stateTranscript].compactMap({ $0 }) { try ensureInside(url, root: root) }

        // An iCloud-evicted file still exists: ask for it and retry at the next sync.
        for url in [stateNote, stateTranscript].compactMap({ $0 }) where isEvicted(url) {
            try? fm.startDownloadingUbiquitousItem(at: url)
            return .skipped
        }

        // Locate: state record whose note exists → vault index → none.
        let indexed = index[m.plaudID]
        let note: URL?
        if let stateNote, fm.fileExists(atPath: stateNote.path) {
            note = stateNote
        } else {
            note = indexed?.note.map(normalized)
        }

        guard let note else { return try await create(m, root: root, folder: folder, people: people) }

        let transcript: URL
        if let stateTranscript, fm.fileExists(atPath: stateTranscript.path) {
            transcript = stateTranscript
        } else if let t = indexed?.transcript {
            transcript = normalized(t)
        } else {
            transcript = transcriptURL(nextTo: note)
        }
        try ensureInside(note, root: root)
        try ensureInside(transcript, root: root)
        if isEvicted(transcript) {
            try? fm.startDownloadingUbiquitousItem(at: transcript)
            return .skipped
        }

        let base = note.deletingPathExtension().lastPathComponent
        let plan = makePlan(m, note: note, transcript: transcript, people: people,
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

    private func create(_ m: ObsidianMeeting, root: URL, folder: URL, people: ObsidianPeople) async throws -> Outcome {
        let base = ObsidianRender.baseName(title: m.title, date: m.date, timeZone: timeZone)
        // `baseName` starts with the local `yyyy-MM-dd` (or `0000-00-00` without a date).
        let yearDir = folder.appendingPathComponent(String(base.prefix(4)), isDirectory: true)

        var n = 1
        var note: URL
        var transcript: URL
        repeat {
            let candidate = n == 1 ? base : "\(base) (\(n))"
            note = yearDir.appendingPathComponent(candidate + ".md")
            transcript = transcriptURL(nextTo: note)
            n += 1
        } while [note, transcript].contains(where: { fm.fileExists(atPath: $0.path) || isEvicted($0) })

        try ensureInside(note, root: root)
        try ensureInside(transcript, root: root)
        let plan = makePlan(m, note: note, transcript: transcript, people: people, aliases: [])
        try fm.createDirectory(at: yearDir, withIntermediateDirectories: true)
        try write(plan.transcriptText, to: transcript, root: root)
        try write(plan.head + ObsidianRender.userTail, to: note, root: root)
        await upsert(m, plan: plan, root: root)
        return .created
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

    private func ensureInside(_ url: URL, root: URL) throws {
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(root.path + "/") else { throw SyncError.outsideVault(path) }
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

    /// Same symlink/standardization treatment as the vault root, so prefixes compare.
    private func normalized(_ url: URL) -> URL {
        url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            .appendingPathComponent(url.lastPathComponent)
    }

    private func relativePath(_ url: URL, root: URL) -> String {
        String(normalized(url).path.dropFirst(root.path.count + 1))
    }

    private func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private struct ConflictError: LocalizedError {
        let fileName: String
        var errorDescription: String? { "\(fileName): marqueur absent, note non modifiée" }
    }
}
