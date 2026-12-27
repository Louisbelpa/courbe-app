import Foundation
import os

/// Logging structuré avec os.Logger pour remplacer les print() dispersés.
/// Usage : AppLogger.sync.info("Message") ou AppLogger.api.error("Erreur : \(err)")
enum AppLogger {
    /// Logs liés à la synchronisation (Enable Banking, Finary).
    static let sync = Logger(subsystem: "com.perso.BanquePerso", category: "sync")
    /// Logs liés aux appels API (requêtes, réponses, erreurs réseau).
    static let api = Logger(subsystem: "com.perso.BanquePerso", category: "api")
    /// Logs liés à la sécurité (Keychain, biométrie, lock).
    static let security = Logger(subsystem: "com.perso.BanquePerso", category: "security")
    /// Logs liés aux données (SwiftData, backup, import/export).
    static let data = Logger(subsystem: "com.perso.BanquePerso", category: "data")
    /// Logs liés au budget et aux alertes.
    static let budget = Logger(subsystem: "com.perso.BanquePerso", category: "budget")
    /// Logs liés au réseau (connectivité).
    static let network = Logger(subsystem: "com.perso.BanquePerso", category: "network")
    /// Logs liés à la persistance SwiftData (sauvegarde, migration, fetch).
    static let persistence = Logger(subsystem: "com.perso.BanquePerso", category: "persistence")
}
