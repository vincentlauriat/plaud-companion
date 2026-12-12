import Foundation

/// Finds notes already written to an Obsidian vault by the `plaud_id` of their front matter.
enum ObsidianVault {
    /// Max bytes read from the start of each file; front matter is far smaller.
    private static let headLimit = 16 * 1024

    typealias Index = [String: (note: URL?, transcript: URL?)]

    /// Walks every `.md` file (hidden directories such as `.obsidian` / `.trash` are skipped)
    /// and keys notes (`type: meeting`) and transcripts (`type: transcript`) by `plaud_id`.
    /// On duplicates (same id and type) the first path in sorted order wins.
    static func indexPlaudIDs(in vault: URL) -> Index {
        scan(vault).index
    }

    /// One walk of the vault: the `plaud_id` index plus the iCloud placeholders
    /// (`.<name>.md.icloud`) of evicted Markdown files, which cannot be read until downloaded.
    /// Hidden directories are skipped; hidden files are only considered as placeholders.
    static func scan(_ vault: URL) -> (index: Index, placeholders: [URL]) {
        guard let walker = FileManager.default.enumerator(
            at: vault,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsPackageDescendants]
        ) else { return ([:], []) }

        var files: [URL] = []
        var placeholders: [URL] = []
        for case let url as URL in walker {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
            if name.hasPrefix(".") {
                if values?.isDirectory == true {
                    walker.skipDescendants()
                } else if values?.isRegularFile == true, name.lowercased().hasSuffix(".md.icloud") {
                    placeholders.append(url)
                }
                continue
            }
            if url.pathExtension.lowercased() == "md", values?.isRegularFile == true {
                files.append(url)
            }
        }
        files.sort { $0.path < $1.path }
        placeholders.sort { $0.path < $1.path }

        var index: Index = [:]
        for url in files {
            guard let (id, type) = identity(of: url) else { continue }
            var entry = index[id] ?? (note: nil, transcript: nil)
            switch type {
            case "meeting": if entry.note == nil { entry.note = url }
            case "transcript": if entry.transcript == nil { entry.transcript = url }
            default: continue
            }
            index[id] = entry
        }
        return (index, placeholders)
    }

    /// `(plaud_id, type)` from the front matter, or nil when absent/unclosed/incomplete/unreadable.
    static func identity(of url: URL) -> (plaudID: String, type: String)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: headLimit) else { return nil }
        let text = String(decoding: data, as: UTF8.self)

        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first == "---" else { return nil }
        guard let end = lines.dropFirst().firstIndex(of: "---") else { return nil }

        var id: String?, type: String?
        for line in lines[1..<end] {
            if let v = value(of: "plaud_id", in: line) { id = v }
            else if let v = value(of: "type", in: line) { type = v }
        }
        guard let id, !id.isEmpty, let type else { return nil }
        return (id, type)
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
