import Foundation

// Fonctions pures autour des jetons (aucune dépendance app) : compilées aussi dans la cible
// de tests `PlaudTests`. Ne jamais logger ni afficher une valeur de jeton.

/// Validation de forme d'un jeton d'intégration Notion avant de l'écrire dans le trousseau.
enum NotionTokenValidator {
    enum Result: Equatable {
        case valid(String)          // jeton nettoyé (espaces / retours à la ligne retirés)
        case empty
        case invalid
    }

    static let prefixes = ["ntn_", "secret_"]
    static let minimumLength = 40

    static func validate(_ raw: String) -> Result {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.isEmpty { return .empty }
        guard prefixes.contains(where: token.hasPrefix),
              token.count >= minimumLength,
              token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
        else { return .invalid }
        return .valid(token)
    }

    /// Quatre derniers caractères, pour montrer quel jeton est enregistré sans le révéler.
    static func hint(for token: String) -> String {
        guard token.count > 8 else { return "…" }
        return "…" + token.suffix(4)
    }
}

/// Lecture de la date `exp` d'un JWT, sans vérifier la signature (simple affichage d'échéance).
enum JWTExpiry {
    static func expiry(of token: String) -> Date? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
        guard let data = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = (obj["exp"] as? NSNumber)?.doubleValue
        else { return nil }
        return Date(timeIntervalSince1970: exp)
    }
}

/// État de la session Plaud d'après l'échéance du refresh token (7 jours glissants).
enum PlaudSessionStatus: Equatable {
    case unknown          // pas de refresh token, ou pas un JWT
    case ok
    case expiringSoon     // moins de `warningWindow` restant
    case expired

    static let warningWindow: TimeInterval = 2 * 24 * 3600

    static func evaluate(refreshExpiresAt: Date?, now: Date = Date()) -> PlaudSessionStatus {
        guard let exp = refreshExpiresAt else { return .unknown }
        if exp <= now { return .expired }
        if exp.timeIntervalSince(now) < warningWindow { return .expiringSoon }
        return .ok
    }
}
