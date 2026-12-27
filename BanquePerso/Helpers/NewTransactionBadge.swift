import Foundation

/// Pastille « nouvelles opérations » de l'onglet Accueil.
///
/// Compter les transactions insérées ne suffit pas : une même opération peut être réinsérée plusieurs fois
/// (annoncée « en attente » puis comptabilisée sous un autre libellé, ou renvoyée par la carte **et** le compte courant,
/// supprimée par la dédup puis réimportée à la synchro suivante). Chaque passage refaisait apparaître la pastille.
/// On garde donc un journal des opérations déjà signalées : une opération n'est annoncée qu'une fois.
enum NewTransactionBadge {

    /// Opération déjà signalée (montant en centimes, libellé normalisé).
    struct Entry: Codable, Equatable {
        var date: Date
        var cents: Int
        var isCredit: Bool
        var label: String
        var isPending: Bool
        /// Opération en attente dont le débit définitif a déjà été vu : elle ne peut plus en couvrir un autre.
        var isSettled = false
    }

    static let reloadNotification = Notification.Name("reloadTabBadges")

    private static let retentionDays = 45
    private static let maxEntries = 500
    /// Au-delà, c'est de l'historique importé, pas une nouveauté.
    private static let maxAnnouncedAgeDays = 30

    private static func journalKey(_ profileId: UUID) -> String {
        ProfileStore.defaultsKey("announcedTransactions", profileId: profileId)
    }

    // MARK: - API

    /// À appeler après chaque import. `countsAsNew: false` (synchro complète) enregistre sans allumer la pastille.
    @MainActor
    static func register(_ summaries: [ImportedTransactionSummary], profileId: UUID, countsAsNew: Bool) {
        guard !summaries.isEmpty else { return }
        let entries = summaries.map {
            Entry(
                date: $0.date,
                cents: Int(($0.amount * 100).rounded()),
                isCredit: $0.isCredit,
                label: RecurringChargeMatching.normalizeLabel($0.label),
                isPending: $0.isPending ?? false
            )
        }
        let result = merge(entries, into: loadJournal(profileId), now: Date())
        saveJournal(result.journal, profileId: profileId)

        guard countsAsNew, result.newCount > 0 else { return }
        ProfilePreferencesStore.store(for: profileId).analyseTabNewTransactionsCount += result.newCount
        NotificationCenter.default.post(name: reloadNotification, object: nil)
    }

    /// L'utilisateur a l'accueil de ce profil sous les yeux : plus rien n'est « nouveau ».
    @MainActor
    static func markSeen(profileId: UUID) {
        let prefs = ProfilePreferencesStore.store(for: profileId)
        if prefs.analyseTabNewTransactionsCount != 0 { prefs.analyseTabNewTransactionsCount = 0 }
    }

    // MARK: - Logique pure

    /// Ajoute `operations` au journal et compte celles qui n'y étaient pas.
    /// Une entrée du journal ne peut couvrir qu'une opération par import : deux achats identiques reçus ensemble comptent pour deux.
    static func merge(_ operations: [Entry], into journal: [Entry], now: Date) -> (journal: [Entry], newCount: Int) {
        var updated = journal
        var available = Set(journal.indices)
        var newCount = 0

        for operation in operations {
            if let index = available
                .filter({ isSameOperation(known: journal[$0], incoming: operation) })
                .min(by: { distance(journal[$0], operation) < distance(journal[$1], operation) }) {
                available.remove(index)
                if journal[index].isPending, !journal[index].isSettled {
                    if operation.isPending {
                        updated[index].date = operation.date
                    } else {
                        // Garder les deux versions : la banque peut renvoyer l'une ou l'autre aux synchros suivantes.
                        updated[index].isSettled = true
                        updated.append(operation)
                    }
                }
            } else {
                updated.append(operation)
                if dayDistance(operation.date, now) <= maxAnnouncedAgeDays { newCount += 1 }
            }
        }

        let kept = updated
            .filter { dayDistance($0.date, now) <= retentionDays }
            .sorted { $0.date > $1.date }
            .prefix(maxEntries)
        return (Array(kept), newCount)
    }

    private static func isSameOperation(known: Entry, incoming: Entry) -> Bool {
        guard known.isCredit == incoming.isCredit, abs(known.cents - incoming.cents) <= 2 else { return false }
        let days = dayDistance(known.date, incoming.date)
        let isFinalDebit = known.isPending && !known.isSettled && !incoming.isPending
        // Débit définitif d'une opération déjà annoncée : libellé et date changent souvent (Boursorama), le montant non.
        if isFinalDebit, known.cents == incoming.cents, days <= 5 { return true }
        // Même opération réimportée : même jour (±1 entre carte et courant). Fenêtre courte pour ne pas avaler
        // un vrai nouvel achat identique (même boulangerie, même montant, deux jours plus tard).
        return days <= (isFinalDebit ? 7 : 1)
            && RecurringChargeMatching.labelsMatch(known.label, incoming.label)
    }

    private static func distance(_ a: Entry, _ b: Entry) -> Double {
        // À date égale, préférer le même libellé.
        abs(a.date.timeIntervalSince(b.date)) + (a.label == b.label ? 0 : 3_600)
    }

    private static func dayDistance(_ a: Date, _ b: Date) -> Int {
        let cal = Calendar.current
        return abs(cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day ?? 0)
    }

    // MARK: - Persistance

    private static func loadJournal(_ profileId: UUID) -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: journalKey(profileId)) else { return [] }
        do {
            return try JSONDecoder().decode([Entry].self, from: data)
        } catch {
            AppLogger.data.error("NewTransactionBadge: décodage impossible — \(error.localizedDescription)")
            return []
        }
    }

    private static func saveJournal(_ journal: [Entry], profileId: UUID) {
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(journal), forKey: journalKey(profileId))
        } catch {
            AppLogger.data.error("NewTransactionBadge: encodage impossible — \(error.localizedDescription)")
        }
    }
}
