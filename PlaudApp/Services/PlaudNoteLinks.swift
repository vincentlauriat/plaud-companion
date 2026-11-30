import Foundation

// Liens internes que Plaud insère dans ses notes depuis novembre 2026, à la place des images
// résolues par `download_link_map` (champ disparu de l'API) :
//   [](plaud://image?type=summaryCard&id=…)            carte de résumé rendue par l'app Plaud,
//                                                       aucune URL exposée par l'API publique
//   [](plaud://highlight-card?title=…&detail=…)        intitulé de bloc
//   [](plaud://source?…&start_time=…&end_time=…)       renvoi vers un passage de la transcription
// Fonctions pures (compilées aussi dans `PlaudTests`).
enum PlaudNoteLinks {
    /// Jeton placé seul sur sa ligne à la place d'une carte ; `NotesView` le remplace par un encart HTML.
    static let cardToken = "§§plaud-summary-card§§"
    /// Schéma des liens d'horodatage produits pour l'affichage, interceptés par `MarkdownWebView`.
    static let sourceScheme = "plaud-source"

    // La requête peut contenir des parenthèses non encodées (`encodeURIComponent` laisse `( )`),
    // d'où un niveau de parenthèses équilibrées autorisé.
    private static let linkPattern = #"\[[^\]]*\]\(plaud://([a-z\-]+)\?((?:[^()\s]|\([^()\s]*\))*)\)"#
    /// Reste d'une ligne de liste vidée de son contenu (`-`, `1.`, `- [ ]`).
    private static let bareListMarker = #"^\s*([-*+]|\d+\.)(\s+\[[ xX]\])?\s*$"#

    /// Markdown pour l'affichage : carte → jeton d'encart, intitulé → `###`, source → lien `[mm:ss](plaud-source:ms)`.
    static func forDisplay(_ markdown: String) -> String {
        rewrite(markdown) { kind, query in
            switch kind {
            case "image": return .line(cardToken)
            case "highlight-card": return title(query).map { .line("### \($0)") } ?? .remove
            case "source":
                guard let ms = startMs(query) else { return .remove }
                return .inline("[\(timecode(ms))](\(sourceScheme):\(ms))")
            default: return .remove
            }
        }
    }

    /// Markdown pour l'export (Word, Notion) : cartes et renvois retirés, intitulés gardés.
    static func forExport(_ markdown: String) -> String {
        rewrite(markdown) { kind, query in
            if kind == "highlight-card", let t = title(query) { return .line("### \(t)") }
            return .remove
        }
    }

    /// Instant (ms) d'un lien `plaud-source:<ms>`.
    static func sourceMs(from url: URL) -> Int? {
        guard url.scheme == sourceScheme else { return nil }
        return Int(url.absoluteString.dropFirst(sourceScheme.count + 1))
    }

    /// `133040` ms → `"02:13"` ; au-delà d'une heure `"1:02:13"`.
    static func timecode(_ ms: Int) -> String {
        let s = max(0, ms) / 1000
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    // MARK: - Interne

    private enum Replacement {
        case remove
        case inline(String)   // reste dans la ligne
        case line(String)     // devient une ligne à part (bloc Markdown)
    }

    private static func rewrite(_ markdown: String, _ map: (String, String) -> Replacement) -> String {
        guard markdown.contains("plaud://"),
              let rx = try? NSRegularExpression(pattern: linkPattern) else { return markdown }
        var lines: [String] = []
        for line in markdown.components(separatedBy: "\n") {
            let ns = line as NSString
            let matches = rx.matches(in: line, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { lines.append(line); continue }
            var text = line
            var blockLines: [String] = []
            // Dans une ligne de tableau, un bloc couperait le tableau : on retire le lien sur place.
            let inTable = line.trimmingCharacters(in: .whitespaces).hasPrefix("|")
            for m in matches.reversed() {
                let kind = ns.substring(with: m.range(at: 1))
                let query = ns.substring(with: m.range(at: 2))
                let replacement: String
                switch map(kind, query) {
                case .remove: replacement = ""
                case .inline(let s): replacement = s
                case .line(let s):
                    replacement = ""
                    if !inTable { blockLines.insert(s, at: 0) }
                }
                text = (text as NSString).replacingCharacters(in: m.range, with: replacement)
            }
            // Un lien retiré laisse souvent un espace final (« texte [](…) ») : on le nettoie.
            while text.hasSuffix(" ") { text.removeLast() }
            let isEmpty = text.trimmingCharacters(in: .whitespaces).isEmpty
                || text.range(of: bareListMarker, options: .regularExpression) != nil
            if !blockLines.isEmpty {
                // Bloc séparé par des lignes vides pour que le Markdown le traite comme tel.
                for b in blockLines { lines.append(contentsOf: [b, ""]) }
            }
            if !isEmpty { lines.append(text) }
        }
        return lines.joined(separator: "\n")
    }

    private static func params(_ query: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            out[kv[0]] = kv[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? kv[1]
        }
        return out
    }

    private static func title(_ query: String) -> String? {
        let t = params(query)["title"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : t
    }

    private static func startMs(_ query: String) -> Int? {
        params(query)["start_time"].flatMap { Int($0) }
    }
}
