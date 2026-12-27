import SwiftData
import Foundation

extension ModelContext {
    /// Sauvegarde le contexte en loggant les erreurs au lieu de les ignorer silencieusement.
    /// Remplace les `try? context.save()` dispersés dans le codebase.
    ///
    /// - Parameter origin: Identifiant de l'appelant affiché dans le log (par défaut `#function`).
    /// - Returns: `true` si la sauvegarde a réussi, `false` sinon.
    @discardableResult
    func safeSave(origin: String = #function) -> Bool {
        let hadChanges = hasChanges
        do {
            try save()
            if hadChanges { StoreChangeTracker.markChanged(container) }
            return true
        } catch {
            AppLogger.persistence.error("[\(origin)] ModelContext.save() failed: \(error.localizedDescription)")
            return false
        }
    }
}

// MARK: - Suivi des changements

/// Numéro qui augmente à chaque enregistrement d'une base : permet de savoir, sans rien relire, qu'un calcul est encore bon.
enum StoreChangeTracker {
    private static let lock = NSLock()
    private static var counter = 0
    private static var lastChangeByContainer: [ObjectIdentifier: Int] = [:]
    /// Enregistrement dont la base d'origine est inconnue : vaut pour toutes.
    private static var lastUnattributedChange = 0

    /// Couvre aussi les enregistrements automatiques de SwiftData et les contextes d'arrière-plan.
    private static let observer: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: ModelContext.didSave, object: nil, queue: nil
    ) { note in
        let changes = (note.userInfo ?? [:]).values.compactMap { $0 as? any Collection }
        if !changes.isEmpty, changes.allSatisfy({ $0.isEmpty }) { return }
        markChanged((note.object as? ModelContext)?.container)
    }

    static func markChanged(_ container: ModelContainer?) {
        lock.lock()
        defer { lock.unlock() }
        counter += 1
        if let container {
            lastChangeByContainer[ObjectIdentifier(container)] = counter
        } else {
            lastUnattributedChange = counter
        }
    }

    static func generation(of container: ModelContainer) -> Int {
        _ = observer
        lock.lock()
        defer { lock.unlock() }
        return max(lastChangeByContainer[ObjectIdentifier(container)] ?? 0, lastUnattributedChange)
    }
}

/// Garde un résultat calculé depuis une base tant que celle-ci n'a pas changé.
/// Modifications non enregistrées : rien n'est lu ni gardé, le calcul est refait.
final class StoreMemo<Key: Hashable, Value> {
    private struct Entry {
        weak var container: ModelContainer?
        let generation: Int
        let value: Value
    }

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]

    func value(for key: Key, in context: ModelContext) -> Value? {
        guard !context.hasChanges else { return nil }
        let generation = StoreChangeTracker.generation(of: context.container)
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key], entry.container === context.container, entry.generation == generation else { return nil }
        return entry.value
    }

    func store(_ value: Value, for key: Key, in context: ModelContext) {
        guard !context.hasChanges else { return }
        let entry = Entry(
            container: context.container,
            generation: StoreChangeTracker.generation(of: context.container),
            value: value
        )
        lock.lock()
        defer { lock.unlock() }
        // Clés périmées (jour passé, ancien réglage) : inutile de les accumuler.
        if entries.count > 32 { entries.removeAll() }
        entries[key] = entry
    }
}
