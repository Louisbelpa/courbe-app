import Foundation
import SwiftData

/// Sauvegarde automatique quotidienne locale dans Documents/AutoBackups/.
/// Conserve les 7 dernières sauvegardes et expose la date du dernier backup.
enum AutoBackupService {

    private static let backupIntervalSeconds: TimeInterval = 24 * 3600
    private static let maxBackupsToKeep = 7
    private static let lastBackupDateKey = "autoBackup_lastDate"
    private static let subfolderName = "AutoBackups"

    // MARK: - Public API

    /// Date du dernier backup automatique (nil si aucun encore).
    static var lastBackupDate: Date? {
        UserDefaults.standard.object(forKey: lastBackupDateKey) as? Date
    }

    /// URL du dossier de sauvegardes automatiques dans Documents (nil si inaccessible).
    static var backupFolderURL: URL? {
        try? FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent(subfolderName)
    }

    /// Déclenche un backup si 24 h se sont écoulées depuis le dernier.
    /// À appeler depuis le MainActor (le `profileManager` et les contextes sont MainActor-bound).
    @MainActor
    static func runIfNeeded(profileManager: ProfileManager) async {
        guard shouldRunBackup() else { return }
        await run(profileManager: profileManager)
    }

    /// Retourne les URLs des backups automatiques triés du plus récent au plus ancien.
    static func existingBackupURLs() -> [URL] {
        guard let folder = backupFolderURL,
              let contents = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles
              ) else { return [] }
        return contents
            .filter { $0.pathExtension == "json" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return da > db
            }
    }

    // MARK: - Private

    private static func shouldRunBackup() -> Bool {
        guard let last = lastBackupDate else { return true }
        return Date().timeIntervalSince(last) >= backupIntervalSeconds
    }

    @MainActor
    private static func run(profileManager: ProfileManager) async {
        guard let folder = backupFolderURL else {
            AppLogger.data.error("AutoBackup: impossible d'accéder au dossier Documents")
            return
        }

        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            AppLogger.data.error("AutoBackup: création dossier échouée — \(error.localizedDescription)")
            return
        }

        guard case .success(let data) = BackupService.exportAllProfilesJSON(profileManager: profileManager) else {
            AppLogger.data.error("AutoBackup: export JSON échoué")
            return
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm"
        let dateStr = formatter.string(from: Date())
        let fileName = "backup_\(dateStr).json"
        let fileURL = folder.appendingPathComponent(fileName)

        do {
            try data.write(to: fileURL)
            UserDefaults.standard.set(Date(), forKey: lastBackupDateKey)
            AppLogger.data.info("AutoBackup: sauvegardé → \(fileName) (\(data.count / 1024) Ko)")
        } catch {
            AppLogger.data.error("AutoBackup: écriture échouée — \(error.localizedDescription)")
            return
        }

        pruneOldBackups(in: folder)
    }

    private static func pruneOldBackups(in folder: URL) {
        let all = existingBackupURLs()
        guard all.count > maxBackupsToKeep else { return }
        for old in all.dropFirst(maxBackupsToKeep) {
            do {
                try FileManager.default.removeItem(at: old)
                AppLogger.data.info("AutoBackup: supprimé ancien backup \(old.lastPathComponent)")
            } catch {
                AppLogger.data.error("AutoBackup: suppression \(old.lastPathComponent) échouée — \(error.localizedDescription)")
            }
        }
    }
}
