import Foundation

/// Contenu Markdown d'une page Notion, en fonctions pures (testables).
enum NotionContent {
    /// Ligne de métadonnées (`> date · durée`) puis chaque section de notes.
    /// Les images restent en chemins relatifs (stables).
    static func body(dateText: String, duration: String, notes: [(title: String, markdown: String)]) -> String {
        var parts: [String] = []
        let meta = [dateText, duration].filter { !$0.isEmpty }.joined(separator: " · ")
        if !meta.isEmpty { parts.append("> \(meta)") }
        for note in notes {
            if !note.title.isEmpty { parts.append("## \(note.title)") }
            if !note.markdown.isEmpty { parts.append(note.markdown) }
        }
        return parts.joined(separator: "\n\n")
    }

    /// Entrée du hash de contenu. La date est l'horodatage Plaud brut (UTC, `startAt ?? createdAt`)
    /// et non la date affichée, qui dépend de la langue et du fuseau : changer l'un ou l'autre ne doit
    /// pas réécrire toutes les pages.
    static func hashInput(title: String, rawDate: String, duration: String,
                          notes: [(title: String, markdown: String)], schemaSignature: String) -> String {
        title + "\n" + body(dateText: rawDate, duration: duration, notes: notes) + "\n" + schemaSignature
    }
}
