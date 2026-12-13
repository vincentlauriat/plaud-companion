import Foundation

/// Per-recording Obsidian sync state. Paths are relative to the vault root.
struct ObsidianSyncRecord: Codable {
    var recordingID: String
    var notePath: String
    var transcriptPath: String
    var contentHash: String
    var syncedAt: Date
}

/// Persists `recordingID → ObsidianSyncRecord` in `Application Support/Plaud/obsidian-sync.json`.
actor ObsidianSyncStore {
    static let shared = ObsidianSyncStore(fileURL: {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Plaud")
        return base.appendingPathComponent("obsidian-sync.json")
    }())

    private let fileURL: URL
    private var cache: [String: ObsidianSyncRecord]?
    /// Upserts not yet written to disk.
    private var dirty = false

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    private func loadAll() -> [String: ObsidianSyncRecord] {
        if let cache { return cache }
        let data = (try? Data(contentsOf: fileURL)) ?? Data()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let records = (try? decoder.decode([ObsidianSyncRecord].self, from: data)) ?? []
        let map = Dictionary(records.map { ($0.recordingID, $0) }, uniquingKeysWith: { _, last in last })
        cache = map
        return map
    }

    func record(for id: String) -> ObsidianSyncRecord? {
        loadAll()[id]
    }

    func allRecords() -> [ObsidianSyncRecord] {
        Array(loadAll().values)
    }

    /// In memory only: `flush()` writes the file (once per sync run).
    func upsert(_ r: ObsidianSyncRecord) {
        var map = loadAll()
        map[r.recordingID] = r
        cache = map
        dirty = true
    }

    /// Writes pending upserts to disk; no-op when nothing changed.
    func flush() {
        guard dirty, let cache else { return }
        persist(cache)
        dirty = false
    }

    /// Clears all state: the next sync re-adopts or recreates every note.
    func reset() {
        cache = [:]
        dirty = false
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func persist(_ map: [String: ObsidianSyncRecord]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sorted = map.values.sorted { $0.recordingID < $1.recordingID }
        try? encoder.encode(sorted).write(to: fileURL, options: .atomic)
    }
}
