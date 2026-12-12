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

    static func baseName(title: String, date: Date?, timeZone: TimeZone) -> String {
        let day = date.map { format($0, "yyyy-MM-dd", timeZone) } ?? "0000-00-00"
        var clean = String(title.unicodeScalars.filter { !forbidden.contains($0) })
        clean = clean.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { clean = "Sans titre" }
        let full = "\(day) — \(clean)"
        guard full.count > 120 else { return full }
        return String(full.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func yaml(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        return "\"\(escaped)\""
    }

    static func noteHead(_ m: ObsidianMeeting, people: ObsidianPeople, aliases: [String],
                         transcriptBase: String, timeZone: TimeZone) -> String {
        var out = "---\ntype: meeting\nsource: plaud\nplaud_id: \(yaml(m.plaudID))\n"
        if let d = m.date { out += "date: \(format(d, "yyyy-MM-dd'T'HH:mm:ssxxx", timeZone))\n" }
        if !aliases.isEmpty { out += "aliases: [\(aliases.map(yaml).joined(separator: ", "))]\n" }
        if let ms = m.durationMs { out += "duration_min: \(Int((Double(ms) / 60000).rounded()))\n" }
        let participants = people.participants(from: m.speakerLabels)
        if !participants.isEmpty {
            out += "participants:\n"
            for p in participants { out += "  - \(yaml("[[\(p)]]"))\n" }
        }
        out += "transcript: \(yaml("[[\(transcriptBase)]]"))\ntags: [meeting, plaud]\n---\n\n"
        out += "# \(m.title)\n\n"
        if let s = m.summary, !s.isEmpty { out += "## Résumé\n\n\(s)\n\n" }
        for n in m.notes { out += "## \(n.title)\n\n\(n.markdown)\n\n" }
        out += marker + "\n"
        return out
    }

    static func merge(newHead: String, existing: String) -> String? {
        guard let r = existing.range(of: marker) else { return nil }
        var rest = existing[r.upperBound...]
        if rest.hasPrefix("\r\n") { rest = rest.dropFirst(2) } else if rest.hasPrefix("\n") { rest = rest.dropFirst() }
        return newHead + rest
    }

    static func transcript(_ m: ObsidianMeeting, people: ObsidianPeople, meetingBase: String) -> String {
        var out = "---\ntype: transcript\nsource: plaud\nplaud_id: \(yaml(m.plaudID))\n"
        out += "meeting: \(yaml("[[\(meetingBase)]]"))\n---\n\n"
        var paragraphs: [String] = []
        var i = 0
        while i < m.segments.count {
            let first = m.segments[i]
            var texts = [first.text]
            var j = i + 1
            while j < m.segments.count, m.segments[j].speaker == first.speaker {
                texts.append(m.segments[j].text); j += 1
            }
            let name = first.speaker.map { people.displayName(for: $0) } ?? "?"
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
