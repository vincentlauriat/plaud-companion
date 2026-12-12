import Foundation

/// Parse les horodatages Plaud. Sans suffixe de fuseau (`2026-11-30T16:00:59.157000`),
/// la valeur est en UTC.
enum PlaudDate {
    /// Créé une seule fois : `Recording.date` est lu des milliers de fois par rendu de la liste
    /// (tri, regroupement), et instancier un formateur à chaque appel saturait le thread principal.
    /// `ISO8601DateFormatter` est thread-safe et ses options ne changent jamais.
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func parse(_ s: String) -> Date? {
        var str = s.trimmingCharacters(in: .whitespaces)
        guard str.count >= 19 else { return nil }

        // Sépare le suffixe de fuseau éventuel (après l'heure).
        let timeStart = str.index(str.startIndex, offsetBy: 11)
        var zone = ""
        if str.hasSuffix("Z") || str.hasSuffix("z") {
            zone = "Z"; str.removeLast()
        } else if let i = str[timeStart...].lastIndex(where: { $0 == "+" || $0 == "-" }) {
            zone = String(str[i...]); str = String(str[..<i])
        }

        // Fraction : 1 à 6 chiffres → tronquée à 3 (millisecondes).
        var fraction = ""
        if let dot = str.firstIndex(of: ".") {
            let digits = str[str.index(after: dot)...]
            guard (1...6).contains(digits.count), digits.allSatisfy(\.isNumber) else { return nil }
            fraction = "." + digits.prefix(3).padding(toLength: 3, withPad: "0", startingAt: 0)
            str = String(str[..<dot])
        }
        if zone.isEmpty { zone = "Z" }
        // "+0100" / "+01" → "+01:00"
        if zone != "Z" {
            let body = zone.dropFirst().replacingOccurrences(of: ":", with: "")
            switch body.count {
            case 2: zone = String(zone.prefix(1)) + body + ":00"
            case 4: zone = String(zone.prefix(1)) + body.prefix(2) + ":" + body.suffix(2)
            default: return nil
            }
        }

        return formatter.date(from: str + (fraction.isEmpty ? ".000" : fraction) + zone)
    }
}
