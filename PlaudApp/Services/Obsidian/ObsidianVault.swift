import Foundation

/// Finds notes already written to an Obsidian vault by the `plaud_id` of their front matter.
enum ObsidianVault {
    /// Max bytes read from the start of each file; front matter is far smaller.
    static let headLimit = 16 * 1024

    typealias Index = [String: (note: URL?, transcript: URL?)]

    /// Result of one vault walk.
    struct Scan {
        /// `plaud_id` → note / transcript, from files whose front matter could be read.
        var index: Index = [:]
        /// Markdown files offloaded by iCloud (dataless, or absent behind a `.<name>.icloud`
        /// placeholder), under their real name. Never read.
        var evicted: [URL] = []
        /// Markdown files present locally whose read failed: their identity is unknown.
        var unreadable: [URL] = []
    }

    /// What the front matter of a file says.
    enum Identity: Equatable {
        case plaud(id: String, type: String)
        /// No front matter, unclosed, or without `plaud_id` / `type`.
        case none
    }

    // MARK: - Defaults (injectable in the sync service)

    /// True when the file's content is not on disk: iCloud reports it not current, the file is a
    /// File Provider dataless file (`SF_DATALESS`), or — older systems — the file is absent but its
    /// `.<name>.icloud` placeholder exists. Metadata only, never reads or downloads the file.
    @Sendable static func isEvicted(_ url: URL) -> Bool {
        var st = stat()
        if lstat(url.path, &st) == 0 {
            if st.st_flags & UInt32(SF_DATALESS) != 0 { return true }
            let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
            if let status = values?.ubiquitousItemDownloadingStatus, status != .current { return true }
            return false
        }
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        return FileManager.default.fileExists(atPath: placeholder.path)
    }

    /// The first `headLimit` bytes of a file.
    @Sendable static func readHead(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: headLimit) ?? Data()
    }

    // MARK: - Scan

    /// Keys notes (`type: meeting`) and transcripts (`type: transcript`) by `plaud_id`.
    /// On duplicates (same id and type) the first path in sorted order wins.
    static func indexPlaudIDs(in vault: URL) -> Index {
        scan(vault).index
    }

    /// One walk of every `.md` file (hidden directories such as `.obsidian` / `.trash` are skipped;
    /// hidden files only count as `.icloud` placeholders). Evicted files are never read.
    static func scan(_ vault: URL,
                     isEvicted: (URL) -> Bool = ObsidianVault.isEvicted,
                     readHead: (URL) throws -> Data = ObsidianVault.readHead) -> Scan {
        guard let walker = FileManager.default.enumerator(
            at: vault,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .ubiquitousItemDownloadingStatusKey],
            options: [.skipsPackageDescendants]
        ) else { return Scan() }

        var files: [URL] = []
        var out = Scan()
        for case let url as URL in walker {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
            if name.hasPrefix(".") {
                if values?.isDirectory == true {
                    walker.skipDescendants()
                } else if values?.isRegularFile == true, name.lowercased().hasSuffix(".md.icloud") {
                    let real = String(name.dropFirst().dropLast(".icloud".count))
                    let realURL = url.deletingLastPathComponent().appendingPathComponent(real)
                    // The real file may already be back (download finished, placeholder lingering).
                    if !FileManager.default.fileExists(atPath: realURL.path) { out.evicted.append(realURL) }
                }
                continue
            }
            if url.pathExtension.lowercased() == "md", values?.isRegularFile == true {
                files.append(url)
            }
        }
        files.sort { $0.path < $1.path }

        for url in files {
            if isEvicted(url) { out.evicted.append(url); continue }
            let identity: Identity
            do { identity = try self.identity(of: url, readHead: readHead) } catch {
                out.unreadable.append(url); continue
            }
            guard case let .plaud(id, type) = identity else { continue }
            var entry = out.index[id] ?? (note: nil, transcript: nil)
            switch type {
            case "meeting": if entry.note == nil { entry.note = url }
            case "transcript": if entry.transcript == nil { entry.transcript = url }
            default: continue
            }
            out.index[id] = entry
        }
        out.evicted.sort { $0.path < $1.path }
        return out
    }

    /// The front matter identity of a file. Throws when the file cannot be read: callers must
    /// never treat an unreadable file as "not ours".
    static func identity(of url: URL,
                         readHead: (URL) throws -> Data = ObsidianVault.readHead) throws -> Identity {
        let text = String(decoding: try readHead(url), as: UTF8.self)

        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first == "---" else { return .none }
        guard let end = lines.dropFirst().firstIndex(of: "---") else { return .none }

        var id: String?, type: String?
        for line in lines[1..<end] {
            if let v = value(of: "plaud_id", in: line) { id = v }
            else if let v = value(of: "type", in: line) { type = v }
        }
        guard let id, !id.isEmpty, let type else { return .none }
        return .plaud(id: id, type: type)
    }

    private static func value(of key: String, in line: String) -> String? {
        let prefix = key + ":"
        guard line.hasPrefix(prefix) else { return nil }
        var v = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        if v.count >= 2, let f = v.first, f == v.last, f == "\"" || f == "'" {
            v = String(v.dropFirst().dropLast())
        }
        return v
    }
}
