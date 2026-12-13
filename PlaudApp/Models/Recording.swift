import Foundation

struct Recording: Codable, Identifiable {
    let id: String
    let name: String?
    let createdAt: String
    let startAt: String?
    let duration: Int?
    /// Date parsée une seule fois au décodage : la liste la lit des milliers de fois par rendu
    /// (tri, regroupement, libellés), et la reparser à chaque lecture saturait le thread principal.
    let date: Date?

    enum CodingKeys: String, CodingKey {
        case id, name
        case createdAt = "created_at"
        case startAt = "start_at"
        case duration
    }

    init(id: String, name: String?, createdAt: String, startAt: String?, duration: Int?) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.startAt = startAt
        self.duration = duration
        self.date = PlaudDate.parse(startAt ?? createdAt)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            name: try c.decodeIfPresent(String.self, forKey: .name),
            createdAt: try c.decode(String.self, forKey: .createdAt),
            startAt: try c.decodeIfPresent(String.self, forKey: .startAt),
            duration: try c.decodeIfPresent(Int.self, forKey: .duration)
        )
    }

    var displayName: String { name.flatMap { $0.isEmpty ? nil : $0 } ?? createdAt }

    var durationFormatted: String {
        guard let ms = duration, ms > 0 else { return "" }
        let s = ms / 1000
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        if h > 0 { return "\(h)h\(String(format: "%02d", m))m" }
        if m > 0 { return "\(m)m\(String(format: "%02d", sec))s" }
        return "\(sec)s"
    }

    var dateFormatted: String {
        guard let d = date else { return (startAt ?? createdAt) }
        return Self.displayFormatter(for: AppLocale.identifier).string(from: d)
    }

    /// Un `DateFormatter` par langue, réutilisé : en créer un par ligne et par rendu coûte cher.
    private static let formatterLock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]

    private static func displayFormatter(for locale: String) -> DateFormatter {
        formatterLock.lock(); defer { formatterLock.unlock() }
        if let f = formatters[locale] { return f }
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        df.locale = Locale(identifier: locale)
        df.timeZone = .autoupdatingCurrent
        formatters[locale] = df
        return df
    }
}

struct RecordingList: Codable {
    let data: [Recording]
}
