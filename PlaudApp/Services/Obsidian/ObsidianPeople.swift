import Foundation

/// Maps Plaud speaker labels to Obsidian person page names (parsed from `_personnes.md`).
struct ObsidianPeople: Equatable {
    var selfLabels: Set<String>
    var map: [String: String]

    static let seed = """
    # Personnes
    Correspondance libellé Plaud → page Obsidian. Modifiable librement.

    - moi: Vincent, Vincent Lauriat
    """ + "\n"

    private static let genericLabel = try! NSRegularExpression(
        pattern: #"^(Speaker|Intervenant|Locuteur|说话人)\s*\d+$"#, options: [.caseInsensitive])

    /// Lines `- moi: a, b` and `- label → page` (or `->`). Other lines are ignored.
    static func parse(_ markdown: String) -> ObsidianPeople {
        var selfLabels = Set<String>()
        var map: [String: String] = [:]
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("-") else { continue }
            let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("moi:") {
                for label in body.dropFirst(4).split(separator: ",") {
                    let t = label.trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty { selfLabels.insert(t) }
                }
                continue
            }
            guard let range = body.range(of: "→") ?? body.range(of: "->") else { continue }
            let key = body[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
            let page = body[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, !page.isEmpty { map[key] = page }
        }
        return ObsidianPeople(selfLabels: selfLabels, map: map)
    }

    /// Mapped page names for the given speaker labels: self and generic labels dropped, de-duplicated, order kept.
    func participants(from labels: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for label in labels {
            if selfLabels.contains(label) { continue }
            let name = map[label] ?? label
            if selfLabels.contains(name) || isGeneric(name) { continue }
            if seen.insert(name).inserted { result.append(name) }
        }
        return result
    }

    /// Mapped name, or the label unchanged (self labels included).
    func displayName(for label: String) -> String {
        if selfLabels.contains(label) { return label }
        return map[label] ?? label
    }

    /// Stable string (sorted) suitable for hashing.
    var signature: String {
        let me = selfLabels.sorted().joined(separator: ",")
        let pairs = map.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        return "moi:\(me)\n\(pairs)"
    }

    private func isGeneric(_ s: String) -> Bool {
        Self.genericLabel.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
}
