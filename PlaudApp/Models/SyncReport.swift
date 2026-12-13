import Foundation

/// Résultat d'une passe de synchronisation, présenté à l'utilisateur.
struct SyncReport {
    var created = 0
    var updated = 0
    var skipped = 0
    var failed = 0
    var errors: [String] = []

    var total: Int { created + updated + skipped + failed }
    var didFail: Bool { failed > 0 }
}
