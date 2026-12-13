import Foundation

struct ObsidianSegment {
    let startMs: Int
    let speaker: String?
    let text: String
}

struct ObsidianMeeting {
    let plaudID: String
    let title: String
    let date: Date?
    let durationMs: Int?
    let summary: String?
    let notes: [(title: String, markdown: String)]
    let speakerLabels: [String]
    let segments: [ObsidianSegment]
}

/// Pure rendering of a recording into Obsidian Markdown.
enum ObsidianRender {
    static let marker = "<!-- plaud-companion:end -->"
    static let userTail = "## Mes notes\n\n"

    private static let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]")

    private static func format(_ date: Date, _ pattern: String, _ tz: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = pattern
        return f.string(from: date)
    }

    /// Control characters (< U+0020, U+007F) become spaces; with `collapse`, runs of spaces become one.
    private static func flatten(_ s: String, collapse: Bool = true) -> String {
        let mapped = String(String.UnicodeScalarView(s.unicodeScalars.map {
            ($0.value < 0x20 || $0.value == 0x7F || $0.value == 0x85 || $0.value == 0x2028 || $0.value == 0x2029) ? " " : $0 }))
        guard collapse else { return mapped }
        return mapped.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    private static func heading(_ title: String) -> String {
        let t = flatten(title).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "Sans titre" : t
    }

    private static let linkSyntax = CharacterSet(charactersIn: "|#^[]")

    /// A page name usable inside `[[...]]`: link syntax (`| # ^ [ ]`) removed, `/` and `\\`
    /// (folder separators) replaced by `-`, trimmed. May be empty.
    static func wikiTarget(_ name: String) -> String {
        let cleaned = String(String.UnicodeScalarView(flatten(name).unicodeScalars.compactMap { c -> Unicode.Scalar? in
            if linkSyntax.contains(c) { return nil }
            return c == "/" || c == "\\" ? "-" : c
        }))
        return flatten(cleaned).trimmingCharacters(in: .whitespaces)
    }

    /// Segment speaker labels are trimmed like participant labels; blank → unknown.
    private static func speakerLabel(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    static func baseName(title: String, date: Date?, timeZone: TimeZone) -> String {
        let day = date.map { format($0, "yyyy-MM-dd", timeZone) } ?? "0000-00-00"
        var clean = String(flatten(title).unicodeScalars.filter { !forbidden.contains($0) })
        clean = flatten(clean).trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { clean = "Sans titre" }
        let full = "\(day) — \(clean)"
        var capped = String(full.prefix(120))
        while capped.utf8.count > 200 { capped.removeLast() }
        return capped.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func yaml(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(flatten(escaped, collapse: false))\""
    }

    static func noteHead(_ m: ObsidianMeeting, people: ObsidianPeople, aliases: [String],
                         transcriptBase: String, timeZone: TimeZone) -> String {
        var out = "---\ntype: meeting\nsource: plaud\nplaud_id: \(yaml(m.plaudID))\n"
        if let d = m.date { out += "date: \(format(d, "yyyy-MM-dd'T'HH:mm:ssxxx", timeZone))\n" }
        if !aliases.isEmpty { out += "aliases: [\(aliases.map(yaml).joined(separator: ", "))]\n" }
        if let ms = m.durationMs { out += "duration_min: \(Int((Double(ms) / 60000).rounded()))\n" }
        var seen = Set<String>()
        let participants = people.participants(from: m.speakerLabels)
            .map(wikiTarget).filter { !$0.isEmpty && seen.insert($0).inserted }
        if !participants.isEmpty {
            out += "participants:\n"
            for p in participants { out += "  - \(yaml("[[\(p)]]"))\n" }
        }
        out += "transcript: \(yaml("[[\(transcriptBase)]]"))\ntags: [meeting, plaud]\n---\n\n"
        out += "# \(heading(m.title))\n\n"
        if let s = m.summary, !s.isEmpty { out += "## Résumé\n\n\(s)\n\n" }
        for n in m.notes { out += "## \(heading(n.title))\n\n\(n.markdown)\n\n" }
        out += marker + "\n"
        return out
    }

    static func merge(newHead: String, existing: String) -> String? {
        var from = existing.startIndex
        while let r = existing.range(of: marker, range: from..<existing.endIndex) {
            let atStart = r.lowerBound == existing.startIndex || existing.unicodeScalars[..<r.lowerBound].last == "\n"
            let after = existing[r.upperBound...]
            if atStart && (after.isEmpty || after.hasPrefix("\n") || after.hasPrefix("\r\n")) {
                var rest = after
                if rest.hasPrefix("\r\n") || rest.hasPrefix("\n") { rest = rest.dropFirst() } // "\r\n" is one Character
                return newHead + rest
            }
            from = r.upperBound
        }
        return nil
    }

    static func transcript(_ m: ObsidianMeeting, people: ObsidianPeople, meetingBase: String) -> String {
        var out = "---\ntype: transcript\nsource: plaud\nplaud_id: \(yaml(m.plaudID))\n"
        out += "meeting: \(yaml("[[\(meetingBase)]]"))\n---\n\n"
        var paragraphs: [String] = []
        var i = 0
        while i < m.segments.count {
            let first = m.segments[i]
            let speaker = speakerLabel(first.speaker)
            var texts = [first.text]
            var j = i + 1
            while j < m.segments.count, speakerLabel(m.segments[j].speaker) == speaker {
                texts.append(m.segments[j].text); j += 1
            }
            let name = speaker.map { people.displayName(for: $0) } ?? "?"
            paragraphs.append("**[\(timestamp(first.startMs))] \(name)** — \(texts.joined(separator: " "))")
            i = j
        }
        return out + paragraphs.joined(separator: "\n\n") + (paragraphs.isEmpty ? "" : "\n")
    }

    private static func timestamp(_ ms: Int) -> String {
        let s = max(0, ms) / 1000
        let (h, m, sec) = (s / 3600, (s % 3600) / 60, s % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }
}
