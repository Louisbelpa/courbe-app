import Foundation
import SwiftData
import SwiftUI

/// Service d'export et d'import complet des données en JSON.
/// Exporte : transactions, comptes, catégories, règles auto, comptes Finary, snapshots, comptes manuels + positions.
enum BackupService {

    // MARK: - Modèles Codable pour l'export

    struct BackupData: Codable {
        let version: Int
        let exportDate: Date
        let transactions: [TransactionBackup]
        let accounts: [AccountBackup]
        let categories: [CategoryBackup]
        let autoRules: [AutoRuleBackup]
        let finaryAccounts: [FinaryAccountBackup]
        let portfolioSnapshots: [PortfolioSnapshotBackup]
        let manualInvestmentAccounts: [ManualInvestmentAccountBackup]
        let savingsGoals: [SavingsGoalBackup]?
        /// Snapshots « Mon épargne » (évolution dans le temps). Absent des anciennes sauvegardes.
        let epargneSnapshots: [EpargneSnapshotBackup]?
        /// Module « Projet immo & épargne ». Absent des anciennes sauvegardes.
        var projet: ProjetBackup? = nil
    }

    struct ProjetBackup: Codable {
        struct Ligne: Codable {
            let id: String
            let scenario: String
            let bloc: String
            let sens: String
            let poste: String
            let montant: Double
            let ordre: Int
        }
        struct Mouvement: Codable {
            let id: String
            let moisCode: Int
            let compte: String
            let montant: Double
            let libelle: String
        }
        struct Tache: Codable {
            let id: String
            let periode: String
            let texte: String
            let faite: Bool
            let ordre: Int
        }
        let parametres: ProjetParametres
        let seedVersion: Int
        let lignes: [Ligne]
        let mouvements: [Mouvement]
        let taches: [Tache]
    }

    /// Export SwiftData d'un profil (même charge utile que l’ancien JSON v1).
    struct ProfileStoreSnapshot: Codable {
        let profileId: UUID
        let store: BackupData
        /// Préférences UserDefaults dont la clé se termine par `_<profileId>` (PropertyList).
        let userDefaultsPropertyList: Data?
    }

    /// Sauvegarde de toute l’app : liste des profils + une base SwiftData par profil (format v2).
    struct FullAppBackup: Codable {
        let version: Int
        let exportDate: Date
        let profiles: [UserProfile]
        let activeProfileId: UUID
        let profileStores: [ProfileStoreSnapshot]
        /// Préférences globales (masquage, devise, notifications, etc.). Absent des anciennes sauvegardes.
        let globalUserDefaultsPropertyList: Data?
    }

    private struct BackupFormatVersion: Codable {
        let version: Int
    }

    struct TransactionBackup: Codable {
        let id: String
        let amount: Double
        let date: Date
        let note: String
        let type: String
        let incomeSource: String?
        let merchant: String
        let isRecurrent: Bool
        let recurrenceFrequencyRaw: String?
        let recurrenceDivisor: Int?
        let isHidden: Bool
        let categoryId: String?
        let accountId: String?
        let finaryTransactionId: String?
        let ebBookingDateRaw: String?
        let ebValueDateRaw: String?
        let ebTransactionDateRaw: String?
        let ebEntryReferenceRaw: String?
        let ebTransactionIdRaw: String?
        let ebReferenceNumber: String?
        let ebApiNote: String?
        let ebResponseKeysSample: String?
        let splitItems: [TransactionSplitBackup]?
        /// Champs absents des anciennes sauvegardes.
        let financeKitTransactionId: String?
        let creditedToManualAccountId: String?
        let debitedFromManualAccountId: String?
        let bankTransactionStatus: String?
        let creditorIban: String?
    }

    struct TransactionSplitBackup: Codable {
        let id: String
        let amount: Double
        let categoryId: String?
    }

    struct AccountBackup: Codable {
        let id: String
        let name: String
        let balance: Double
        let isSavings: Bool
        let sortOrder: Int
        let iconName: String
        let finaryAccountId: String?
        let showInEpargneSection: Bool
        let colorHex: String?
        let isHidden: Bool
        let manualBalanceAsOfDate: Date?
    }

    struct EpargneSnapshotBackup: Codable {
        let date: Date
        let total: Double
    }

    struct CategoryBackup: Codable {
        let id: String
        let name: String
        let icon: String
        let colorHex: String
        let isDefault: Bool
        let sortOrder: Int
        let budgetAmount: Double?
    }

    struct AutoRuleBackup: Codable {
        let id: String
        let keyword: String
        let categoryId: String
        let isActive: Bool
        let sortOrder: Int
    }

    struct FinaryAccountBackup: Codable {
        let id: String
        let name: String
        let balance: Double
        let bankName: String?
        let accountType: String?
        let currencyCode: String
        let lastSyncedAt: Date
        let isHidden: Bool
        let upnl: Double?
        let buyingValue: Double?
    }

    struct PortfolioSnapshotBackup: Codable {
        let date: Date
        let finaryTotal: Double
        let powensTotal: Double
    }

    struct ManualInvestmentAccountBackup: Codable {
        let id: String
        let name: String
        let isHidden: Bool
        let createdAt: Date
        let updatedAt: Date
        let positions: [ManualPositionBackup]
    }

    struct ManualPositionBackup: Codable {
        let id: String
        let symbol: String
        let name: String
        let quantity: Double
        let purchasePrice: Double
        let purchaseDate: Date
        let currencyCode: String
        let lastPrice: Double?
        let lastPriceUpdatedAt: Date?
    }

    struct SavingsGoalBackup: Codable {
        let id: String
        let name: String
        let targetAmount: Double
        let currentAmount: Double
        let icon: String
        let colorHex: String
        let deadline: Date?
        let createdAt: Date
        let isCompleted: Bool
    }

    // MARK: - UserDefaults (sauvegarde complète hors Keychain)

    /// Clés UserDefaults globales utiles à la restauration (hors migrations Keychain / bootstrap).
    private static let globalUserDefaultsBackupKeys: [String] = [
        "maskAmounts",
        "maskAmounts.legacyMigrationDone",
        "selectedAccentTheme",
        "appearanceMode",
        "userCurrency",
        "currencyRatesLastUpdated",
        "globalSearch_recentSearches",
        UserDefaultsKeys.notificationsMorningEnabled,
        UserDefaultsKeys.notificationsEveningEnabled,
        UserDefaultsKeys.notificationsMorningTimeHour,
        UserDefaultsKeys.notificationsMorningTimeMinute,
        UserDefaultsKeys.notificationsEveningTimeHour,
        UserDefaultsKeys.notificationsEveningTimeMinute,
        UserDefaultsKeys.billReminderEnabled,
        UserDefaultsKeys.billReminderDaysBefore,
        "billRemindersEnabled",
        "billReminderMinAmount",
        SmartAlertStore.notificationsEnabledKey,
        "appLockEnabled",
        "appLockTimeoutSeconds",
    ]

    /// Clés per-profil connues de l'app (bases, sans le suffixe `_<UUID>`).
    /// Whitelist explicite — évite de capturer des clés internes de frameworks (SwiftData, CoreData, etc.)
    /// qui pourraient avoir des types inattendus et crasher lors de la restauration.
    private static let profileScopedUserDefaultsBaseKeys: [String] = [
        "salaryDay",
        "lastRefreshDate",
        "lastBackgroundRefreshDate",
        "lastApiBalanceForNotifications",
        "lastApiBalanceForNotificationsDate",
        "analyseTabNewTransactionsCount",
        "parametresHasAccountError",
        "syncHistory",
        "autoCarryOverHistory",
        "autoCarryOverPeriodStart",
        "autoCarryOverAmount",
        "autoCarryOverDetectedSalary",
        "autoCarryOverRawBalance",
        "autoCarryOverNetOther",
        "customPendingBookEquivalences",
        "forcedMonthlyRecurringKeywords",
        "salaryCustomKeywords",
        "lastBudgetAlertDate",
        "billRemindersLastScheduled",
        "boursoramaImportDebugSnapshots",
        "bankBalanceJournal",
        "plannedRefunds",
        "recurrenceEndDates",
        "variableAmountRefundLabels",
        SharedAccountConfig.baseKey,
        SmartAlertStore.Journal.dismissed.rawValue,
    ]

    /// Exporte les entrées UserDefaults per-profil depuis une whitelist explicite.
    static func propertyListDataForUserDefaults(matchingProfileId profileId: UUID) -> Data? {
        let ud = UserDefaults.standard
        let suffix = "_\(profileId.uuidString)"
        var dict: [String: Any] = [:]
        for base in profileScopedUserDefaultsBaseKeys {
            let key = base + suffix
            if let v = ud.object(forKey: key) {
                dict[key] = v
            }
        }
        guard !dict.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    }

    private static func propertyListDataForGlobalUserDefaults() -> Data? {
        let ud = UserDefaults.standard
        var dict: [String: Any] = [:]
        for key in globalUserDefaultsBackupKeys {
            if let v = ud.object(forKey: key) {
                dict[key] = v
            }
        }
        guard !dict.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    }

    /// Réinjecte un dictionnaire plist dans `UserDefaults.standard`.
    static func restoreUserDefaults(from plist: Data) {
        guard let obj = try? PropertyListSerialization.propertyList(from: plist, options: [], format: nil) as? [String: Any] else {
            AppLogger.data.error("Backup: plist UserDefaults illisible")
            return
        }
        let ud = UserDefaults.standard
        for (k, v) in obj {
            ud.set(v, forKey: k)
        }
    }

    // MARK: - Export

    @MainActor
    static func backupData(from context: ModelContext) throws -> BackupData {
            let transactions = try context.fetch(FetchDescriptor<Transaction>())
            let accounts = try context.fetch(FetchDescriptor<Account>())
            let categories = try context.fetch(FetchDescriptor<Category>())
            let rules = try context.fetch(FetchDescriptor<AutoCategorizationRule>())
            let finaryAccounts = try context.fetch(FetchDescriptor<FinaryAccount>())
            let snapshots = try context.fetch(FetchDescriptor<PortfolioSnapshot>())
            let epargneSnapshots = try context.fetch(FetchDescriptor<EpargneSnapshot>())
            let manualAccounts = try context.fetch(FetchDescriptor<ManualInvestmentAccount>())
            let savingsGoals = try context.fetch(FetchDescriptor<SavingsGoal>())
            let projet = try projetBackup(from: context)

            var data = BackupData(
                version: 2,
                exportDate: .now,
                transactions: transactions.map { tx in
                    TransactionBackup(
                        id: tx.id.uuidString,
                        amount: tx.amount,
                        date: tx.date,
                        note: tx.note,
                        type: tx.type.rawValue,
                        incomeSource: tx.incomeSource?.rawValue,
                        merchant: tx.merchant,
                        isRecurrent: tx.isRecurrent,
                        recurrenceFrequencyRaw: tx.recurrenceFrequencyRaw,
                        recurrenceDivisor: tx.recurrenceDivisor,
                        isHidden: tx.isHidden,
                        categoryId: tx.category?.id.uuidString,
                        accountId: tx.account?.id.uuidString,
                        finaryTransactionId: tx.finaryTransactionId,
                        ebBookingDateRaw: tx.ebBookingDateRaw,
                        ebValueDateRaw: tx.ebValueDateRaw,
                        ebTransactionDateRaw: tx.ebTransactionDateRaw,
                        ebEntryReferenceRaw: tx.ebEntryReferenceRaw,
                        ebTransactionIdRaw: tx.ebTransactionIdRaw,
                        ebReferenceNumber: tx.ebReferenceNumber,
                        ebApiNote: tx.ebApiNote,
                        ebResponseKeysSample: tx.ebResponseKeysSample,
                        splitItems: tx.splitItems.map { split in
                            TransactionSplitBackup(
                                id: split.id.uuidString,
                                amount: split.amount,
                                categoryId: split.category?.id.uuidString
                            )
                        },
                        financeKitTransactionId: tx.financeKitTransactionId,
                        creditedToManualAccountId: tx.creditedToManualAccountId?.uuidString,
                        debitedFromManualAccountId: tx.debitedFromManualAccountId?.uuidString,
                        bankTransactionStatus: tx.bankTransactionStatus,
                        creditorIban: tx.creditorIban
                    )
                },
                accounts: accounts.map { acc in
                    AccountBackup(
                        id: acc.id.uuidString,
                        name: acc.name,
                        balance: acc.balance,
                        isSavings: acc.isSavings,
                        sortOrder: acc.sortOrder,
                        iconName: acc.iconName,
                        finaryAccountId: acc.finaryAccountId,
                        showInEpargneSection: acc.showInEpargneSection,
                        colorHex: acc.colorHex,
                        isHidden: acc.isHidden,
                        manualBalanceAsOfDate: acc.manualBalanceAsOfDate
                    )
                },
                categories: categories.map { cat in
                    CategoryBackup(
                        id: cat.id.uuidString,
                        name: cat.name,
                        icon: cat.icon,
                        colorHex: cat.colorHex,
                        isDefault: cat.isDefault,
                        sortOrder: cat.sortOrder,
                        budgetAmount: cat.budgetAmount
                    )
                },
                autoRules: rules.map { rule in
                    AutoRuleBackup(
                        id: rule.id.uuidString,
                        keyword: rule.keyword,
                        categoryId: rule.categoryId.uuidString,
                        isActive: rule.isActive,
                        sortOrder: rule.sortOrder
                    )
                },
                finaryAccounts: finaryAccounts.map { fa in
                    FinaryAccountBackup(
                        id: fa.id,
                        name: fa.name,
                        balance: fa.balance,
                        bankName: fa.bankName,
                        accountType: fa.accountType,
                        currencyCode: fa.currencyCode,
                        lastSyncedAt: fa.lastSyncedAt,
                        isHidden: fa.isHidden,
                        upnl: fa.upnl,
                        buyingValue: fa.buyingValue
                    )
                },
                portfolioSnapshots: snapshots.map { snap in
                    PortfolioSnapshotBackup(
                        date: snap.date,
                        finaryTotal: snap.finaryTotal,
                        powensTotal: snap.powensTotal
                    )
                },
                manualInvestmentAccounts: manualAccounts.map { ma in
                    ManualInvestmentAccountBackup(
                        id: ma.id.uuidString,
                        name: ma.name,
                        isHidden: ma.isHidden,
                        createdAt: ma.createdAt,
                        updatedAt: ma.updatedAt,
                        positions: ma.positions.map { pos in
                            ManualPositionBackup(
                                id: pos.id.uuidString,
                                symbol: pos.symbol,
                                name: pos.name,
                                quantity: pos.quantity,
                                purchasePrice: pos.purchasePrice,
                                purchaseDate: pos.purchaseDate,
                                currencyCode: pos.currencyCode,
                                lastPrice: pos.lastPrice,
                                lastPriceUpdatedAt: pos.lastPriceUpdatedAt
                            )
                        }
                    )
                },
                savingsGoals: savingsGoals.map { sg in
                    SavingsGoalBackup(
                        id: sg.id.uuidString,
                        name: sg.name,
                        targetAmount: sg.targetAmount,
                        currentAmount: sg.currentAmount,
                        icon: sg.icon,
                        colorHex: sg.colorHex,
                        deadline: sg.deadline,
                        createdAt: sg.createdAt,
                        isCompleted: sg.isCompleted
                    )
                },
                epargneSnapshots: epargneSnapshots.map { es in
                    EpargneSnapshotBackup(date: es.date, total: es.total)
                }
            )
            data.projet = projet
            return data
    }

    /// Export du module Projet immo (nil s'il n'a jamais été ouvert sur ce profil, ou n'a que les chiffres d'exemple).
    static func projetBackup(from context: ModelContext) throws -> ProjetBackup? {
        guard let reglages = try context.fetch(FetchDescriptor<ProjetReglages>()).first,
              reglages.seedVersion != ProjetSeed.exemple else { return nil }
        let lignes = try context.fetch(FetchDescriptor<ProjetLigneBudget>())
        let mouvements = try context.fetch(FetchDescriptor<ProjetMouvementEpargne>())
        let taches = try context.fetch(FetchDescriptor<ProjetTache>())
        return ProjetBackup(
            parametres: reglages.parametres,
            seedVersion: reglages.seedVersion,
            lignes: lignes.map {
                .init(id: $0.id.uuidString, scenario: $0.scenarioRaw, bloc: $0.blocRaw, sens: $0.sensRaw,
                      poste: $0.poste, montant: $0.montant, ordre: $0.ordre)
            },
            mouvements: mouvements.map {
                .init(id: $0.id.uuidString, moisCode: $0.moisCode, compte: $0.compte, montant: $0.montant, libelle: $0.libelle)
            },
            taches: taches.map {
                .init(id: $0.id.uuidString, periode: $0.periode, texte: $0.texte, faite: $0.faite, ordre: $0.ordre)
            }
        )
    }

    /// Restaure le module Projet immo, sauf si le profil cible a déjà le sien (les chiffres d'exemple sont remplacés).
    /// - Returns: `false` si rien n'a été importé.
    @discardableResult
    static func importProjet(_ backup: ProjetBackup, into context: ModelContext) -> Bool {
        do {
            let existants = try context.fetch(FetchDescriptor<ProjetReglages>())
            guard existants.allSatisfy({ $0.seedVersion == ProjetSeed.exemple }) else { return false }
            if !existants.isEmpty {
                existants.forEach { context.delete($0) }
                try context.fetch(FetchDescriptor<ProjetLigneBudget>()).forEach { context.delete($0) }
                try context.fetch(FetchDescriptor<ProjetMouvementEpargne>()).forEach { context.delete($0) }
                try context.fetch(FetchDescriptor<ProjetTache>()).forEach { context.delete($0) }
            }
        } catch {
            AppLogger.data.error("importProjet: lecture impossible — \(error.localizedDescription)")
            return false
        }
        context.insert(ProjetReglages(parametres: backup.parametres, seedVersion: backup.seedVersion))
        let anciens = ProjetBloc.correspondance(
            blocs: backup.lignes.sorted { $0.ordre < $1.ordre }.map(\.bloc), parametres: backup.parametres
        )
        for l in backup.lignes {
            let ligne = ProjetLigneBudget(
                id: UUID(uuidString: l.id) ?? UUID(),
                scenario: ProjetScenario(rawValue: l.scenario) ?? .sansEnfant,
                bloc: ProjetBloc(rawValue: l.bloc) ?? anciens[l.bloc] ?? .commun,
                sens: ProjetSens(rawValue: l.sens) ?? .sortie,
                poste: l.poste, montant: l.montant, ordre: l.ordre
            )
            context.insert(ligne)
        }
        for m in backup.mouvements {
            context.insert(ProjetMouvementEpargne(
                id: UUID(uuidString: m.id) ?? UUID(), mois: YearMonth(code: m.moisCode),
                compte: m.compte, montant: m.montant, libelle: m.libelle
            ))
        }
        for t in backup.taches {
            context.insert(ProjetTache(
                id: UUID(uuidString: t.id) ?? UUID(), periode: t.periode, texte: t.texte, faite: t.faite, ordre: t.ordre
            ))
        }
        return true
    }

    @MainActor
    static func exportJSON(context: ModelContext) -> Result<Data, Error> {
        do {
            let backup = try backupData(from: context)
            let transactions = try context.fetch(FetchDescriptor<Transaction>())
            let accounts = try context.fetch(FetchDescriptor<Account>())
            let categories = try context.fetch(FetchDescriptor<Category>())
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(backup)

            AppLogger.data.info("Export JSON : \(transactions.count) transactions, \(accounts.count) comptes, \(categories.count) catégories")
            return .success(data)
        } catch {
            AppLogger.data.error("Erreur export JSON : \(error.localizedDescription)")
            return .failure(error)
        }
    }

    /// Exporte tous les profils (JSON v2 : métadonnées + une base par profil).
    @MainActor
    static func exportAllProfilesJSON(profileManager: ProfileManager) -> Result<Data, Error> {
        do {
            var snapshots: [ProfileStoreSnapshot] = []
            snapshots.reserveCapacity(profileManager.profiles.count)
            for profile in profileManager.profiles {
                let ctx = profileManager.containerFor(profile).mainContext
                let store = try backupData(from: ctx)
                let udPlist = propertyListDataForUserDefaults(matchingProfileId: profile.id)
                snapshots.append(ProfileStoreSnapshot(profileId: profile.id, store: store, userDefaultsPropertyList: udPlist))
            }
            let full = FullAppBackup(
                version: 2,
                exportDate: .now,
                profiles: profileManager.profiles,
                activeProfileId: profileManager.activeProfile.id,
                profileStores: snapshots,
                globalUserDefaultsPropertyList: propertyListDataForGlobalUserDefaults()
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(full)
            AppLogger.data.info("Export JSON multi-profils : \(profileManager.profiles.count) profil(s)")
            return .success(data)
        } catch {
            AppLogger.data.error("Erreur export JSON multi-profils : \(error.localizedDescription)")
            return .failure(error)
        }
    }

    /// Génère un fichier temporaire pour le partage via ShareLink (tous les profils, v2).
    @MainActor
    static func exportToTempFile(profileManager: ProfileManager) -> URL? {
        guard case .success(let data) = exportAllProfilesJSON(profileManager: profileManager) else { return nil }
        let dateStr = DateFormatter.localizedString(from: .now, dateStyle: .short, timeStyle: .none)
            .replacingOccurrences(of: "/", with: "-")
        let fileName = "BanquePerso_backup_\(dateStr).json"
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: tempURL)
            return tempURL
        } catch {
            AppLogger.data.error("Impossible d'écrire le fichier temporaire : \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Profile Mapping Resolution

    /// Résultat de la résolution d'un profil backup vers un profil existant sur l'appareil.
    /// Fonction pure — aucune dépendance FileManager ni ModelContainer — pleinement testable.
    struct ProfileResolution {
        /// Profil final à enregistrer (storeRelativePath peut être adapté vers `reusingProfile`)
        let finalProfile: UserProfile
        /// Profil existant dont le container/fichier doit être réutilisé (nil → nouveau store)
        let reusingProfile: UserProfile?
        /// UUID original du backup (pour retrouver le store payload dans `storesById`)
        let backupProfileId: UUID
    }

    /// Résout le mapping backup→profil existant en 3 niveaux, sans effets de bord.
    ///
    /// 1. **UUID exact** : le profil backup a le même UUID qu'un profil existant.
    /// 2. **Même chemin** : UUID différent mais même `storeRelativePath` (ex. réinstall avec nouvel UUID).
    /// 3. **Positionnement** : aucun match — réutiliser le Nième container disponible en adaptant
    ///    `storeRelativePath` au fichier physique existant (ex. backup cross-device).
    /// Si plus aucun container disponible : `reusingProfile = nil` → nouveau store à créer.
    static func resolveProfileMappings(
        backupProfiles: [UserProfile],
        existingProfiles: [UserProfile]
    ) -> [ProfileResolution] {
        var used = Set<UUID>()
        var resolved: [ProfileResolution?] = Array(repeating: nil, count: backupProfiles.count)
        var unmatched: [Int] = []

        // Passe 1 : UUID exact ou même chemin
        for (i, bp) in backupProfiles.enumerated() {
            if let existing = existingProfiles.first(where: { $0.id == bp.id && !used.contains($0.id) }) {
                used.insert(existing.id)
                resolved[i] = ProfileResolution(finalProfile: bp, reusingProfile: existing, backupProfileId: bp.id)
            } else if let existing = existingProfiles.first(where: {
                $0.storeRelativePath == bp.storeRelativePath && !used.contains($0.id)
            }) {
                used.insert(existing.id)
                resolved[i] = ProfileResolution(finalProfile: bp, reusingProfile: existing, backupProfileId: bp.id)
            } else {
                unmatched.append(i)
            }
        }

        // Passe 2 : fallback positionnel ou création neuve
        let unused = existingProfiles.filter { !used.contains($0.id) }
        var cursor = 0
        for i in unmatched {
            let bp = backupProfiles[i]
            if cursor < unused.count {
                let reuse = unused[cursor]; cursor += 1
                used.insert(reuse.id)
                // Adapter le profil backup pour pointer vers le fichier physique existant
                let adapted = UserProfile(
                    id: bp.id,
                    name: bp.name,
                    icon: bp.icon,
                    colorHex: bp.colorHex,
                    storeRelativePath: reuse.storeRelativePath,
                    showBourse: bp.showBourse,
                    showEpargne: bp.showEpargne,
                    showFinanceAssistant: bp.showFinanceAssistant,
                    showProjetImmo: bp.showProjetImmo,
                    savingsGoalPercent: bp.savingsGoalPercent,
                    salaryPeriodAnchorProfileId: bp.salaryPeriodAnchorProfileId
                )
                resolved[i] = ProfileResolution(finalProfile: adapted, reusingProfile: reuse, backupProfileId: bp.id)
            } else {
                resolved[i] = ProfileResolution(finalProfile: bp, reusingProfile: nil, backupProfileId: bp.id)
            }
        }

        return resolved.map { $0! }
    }

    // MARK: - Import

    /// Erreurs d'import explicites pour l'utilisateur.
    enum ImportError: LocalizedError {
        case invalidJSON
        case unsupportedVersion(Int)
        case corruptedData(String)
        case multiProfileBackupNeedsFullRestore

        var errorDescription: String? {
            switch self {
            case .invalidJSON:
                return "Le fichier n'est pas une sauvegarde BanquePerso valide. Vérifiez que c'est bien un fichier JSON exporté depuis l'app."
            case .unsupportedVersion(let v):
                return "Ce fichier utilise le format v\(v), non supporté par cette version de l'app. Mettez à jour l'app."
            case .corruptedData(let detail):
                return "Le fichier est corrompu ou incomplet : \(detail)"
            case .multiProfileBackupNeedsFullRestore:
                return "Ce fichier contient plusieurs profils (format v2). Importez-le depuis Outils & Données dans l'app : la restauration remplace la liste des profils."
            }
        }
    }

    private static func decodingErrorDetail(_ decodingError: DecodingError) -> String {
        switch decodingError {
        case .keyNotFound(let key, _):
            return "champ manquant « \(key.stringValue) »"
        case .typeMismatch(let type, let ctx):
            return "type incorrect pour « \(ctx.codingPath.map(\.stringValue).joined(separator: ".")) » (attendu \(type))"
        case .dataCorrupted(let ctx):
            return ctx.debugDescription
        default:
            return decodingError.localizedDescription
        }
    }

    /// Import JSON d'un seul profil dans un contexte (tests et chemins simples).
    @MainActor
    static func importJSON(data: Data, context: ModelContext) -> Result<ImportResult, Error> {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let ver = try decoder.decode(BackupFormatVersion.self, from: data)
            guard ver.version == 1 || ver.version == 2 else {
                return .failure(ImportError.unsupportedVersion(ver.version))
            }
            if ver.version == 2,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               obj["profileStores"] != nil {
                return .failure(ImportError.multiProfileBackupNeedsFullRestore)
            }
        } catch {
            return .failure(ImportError.invalidJSON)
        }
        let backup: BackupData
        do {
            backup = try decoder.decode(BackupData.self, from: data)
        } catch let e as DecodingError {
            return .failure(ImportError.corruptedData(decodingErrorDetail(e)))
        } catch {
            return .failure(ImportError.invalidJSON)
        }
        return importBackupData(backup: backup, into: context)
    }

    /// Import v1/v2 (bloc `BackupData` pour le profil courant) ou sauvegarde multi-profils `FullAppBackup`.
    /// `async` car le chemin v2 multi-profils délègue à `applyFullAppBackup` qui importe en background.
    @MainActor
    static func importBackup(data: Data, profileManager: ProfileManager, singleProfileContext: ModelContext) async -> Result<ImportResult, Error> {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let ver: BackupFormatVersion
        do {
            ver = try decoder.decode(BackupFormatVersion.self, from: data)
        } catch {
            return .failure(ImportError.invalidJSON)
        }
        switch ver.version {
        case 1:
            let backup: BackupData
            do {
                backup = try decoder.decode(BackupData.self, from: data)
            } catch let e as DecodingError {
                return .failure(ImportError.corruptedData(decodingErrorDetail(e)))
            } catch {
                return .failure(ImportError.invalidJSON)
            }
            return importBackupData(backup: backup, into: singleProfileContext)
        case 2:
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               obj["profileStores"] != nil {
                let full: FullAppBackup
                do {
                    full = try decoder.decode(FullAppBackup.self, from: data)
                } catch let e as DecodingError {
                    return .failure(ImportError.corruptedData(decodingErrorDetail(e)))
                } catch {
                    return .failure(ImportError.invalidJSON)
                }
                if full.version != 2 {
                    return .failure(ImportError.unsupportedVersion(full.version))
                }
                do {
                    let result = try await profileManager.applyFullAppBackup(full)
                    return .success(result)
                } catch {
                    return .failure(error)
                }
            }
            let backup: BackupData
            do {
                backup = try decoder.decode(BackupData.self, from: data)
            } catch let e as DecodingError {
                return .failure(ImportError.corruptedData(decodingErrorDetail(e)))
            } catch {
                return .failure(ImportError.invalidJSON)
            }
            return importBackupData(backup: backup, into: singleProfileContext)
        default:
            return .failure(ImportError.unsupportedVersion(ver.version))
        }
    }

    /// Supprime tous les objets SwiftData d’un contexte (préparation avant ré-import).
    /// `nonisolated` : peut être appelé depuis un thread background (le contexte doit être
    /// créé et utilisé exclusivement sur ce même thread).
    static func clearAllModelData(in context: ModelContext) {
        func deleteAll<T: PersistentModel>(_ type: T.Type) {
            if let objects = try? context.fetch(FetchDescriptor<T>()) {
                for obj in objects { context.delete(obj) }
            }
        }
        deleteAll(Transaction.self)
        deleteAll(TransactionSplit.self)
        deleteAll(Category.self)
        deleteAll(Account.self)
        deleteAll(FinaryAccount.self)
        deleteAll(AutoCategorizationRule.self)
        deleteAll(PortfolioSnapshot.self)
        deleteAll(EpargneSnapshot.self)
        deleteAll(ManualInvestmentAccount.self)
        deleteAll(ManualInvestmentPosition.self)
        deleteAll(SavingsGoal.self)
        deleteAll(ProjetLigneBudget.self)
        deleteAll(ProjetMouvementEpargne.self)
        deleteAll(ProjetReglages.self)
        deleteAll(ProjetTache.self)
        context.safeSave(origin: "clearAllModelData")
    }

    /// Importe le charge utile d’un seul profil (bloc `store` v1).
    /// `nonisolated` : peut être appelé depuis un thread background (le contexte doit être
    /// créé et utilisé exclusivement sur ce même thread).
    static func importBackupData(backup: BackupData, into context: ModelContext) -> Result<ImportResult, Error> {
        do {
            if backup.version > 2 {
                return .failure(ImportError.unsupportedVersion(backup.version))
            }

            // Récupère les IDs existants pour éviter les doublons lors d'un ré-import
            let existingCategoryIDs = Set(
                (try? context.fetch(FetchDescriptor<Category>()))?.map(\.id) ?? []
            )
            let existingAccountIDs = Set(
                (try? context.fetch(FetchDescriptor<Account>()))?.map(\.id) ?? []
            )
            let existingTransactionIDs = Set(
                (try? context.fetch(FetchDescriptor<Transaction>()))?.map(\.id) ?? []
            )
            let existingRuleIDs = Set(
                (try? context.fetch(FetchDescriptor<AutoCategorizationRule>()))?.map(\.id) ?? []
            )
            let existingFinaryAccountIDs = Set(
                (try? context.fetch(FetchDescriptor<FinaryAccount>()))?.map(\.id) ?? []
            )
            let existingManualAccountIDs = Set(
                (try? context.fetch(FetchDescriptor<ManualInvestmentAccount>()))?.map(\.id) ?? []
            )
            let existingManualPositionIDs = Set(
                (try? context.fetch(FetchDescriptor<ManualInvestmentPosition>()))?.map(\.id) ?? []
            )
            let existingSavingsGoalIDs = Set(
                (try? context.fetch(FetchDescriptor<SavingsGoal>()))?.map(\.id) ?? []
            )
            let existingSnapshotSignatures = Set(
                (try? context.fetch(FetchDescriptor<PortfolioSnapshot>()))?.map {
                    "\($0.date.timeIntervalSince1970)|\($0.finaryTotal)|\($0.powensTotal)"
                } ?? []
            )
            let existingEpargneSnapshotSignatures = Set(
                (try? context.fetch(FetchDescriptor<EpargneSnapshot>()))?.map {
                    "\($0.date.timeIntervalSince1970)|\($0.total)"
                } ?? []
            )

            var result = ImportResult()

            // 1. Catégories (en premier car référencées par les transactions)
            var categoryMap: [String: Category] = [:]
            for catBackup in backup.categories {
                let catId = UUID(uuidString: catBackup.id) ?? UUID()
                if existingCategoryIDs.contains(catId) {
                    if let existing = try? context.fetch(FetchDescriptor<Category>(predicate: #Predicate { $0.id == catId })).first {
                        categoryMap[catBackup.id] = existing
                    }
                    continue
                }
                let cat = Category(
                    id: catId,
                    name: catBackup.name,
                    icon: catBackup.icon,
                    colorHex: catBackup.colorHex,
                    isDefault: catBackup.isDefault,
                    sortOrder: catBackup.sortOrder,
                    budgetAmount: catBackup.budgetAmount
                )
                context.insert(cat)
                categoryMap[catBackup.id] = cat
                result.categoriesImported += 1
            }

            // 2. Comptes
            var accountMap: [String: Account] = [:]
            for accBackup in backup.accounts {
                let accId = UUID(uuidString: accBackup.id) ?? UUID()
                if existingAccountIDs.contains(accId) {
                    if let existing = try? context.fetch(FetchDescriptor<Account>(predicate: #Predicate { $0.id == accId })).first {
                        accountMap[accBackup.id] = existing
                    }
                    continue
                }
                let acc = Account(
                    id: accId,
                    name: accBackup.name,
                    balance: accBackup.balance,
                    isSavings: accBackup.isSavings,
                    sortOrder: accBackup.sortOrder,
                    iconName: accBackup.iconName,
                    finaryAccountId: accBackup.finaryAccountId,
                    showInEpargneSection: accBackup.showInEpargneSection,
                    colorHex: accBackup.colorHex,
                    manualBalanceAsOfDate: accBackup.manualBalanceAsOfDate
                )
                acc.isHidden = accBackup.isHidden
                context.insert(acc)
                accountMap[accBackup.id] = acc
                result.accountsImported += 1
            }

            // 3. Transactions
            for txBackup in backup.transactions {
                let txId = UUID(uuidString: txBackup.id) ?? UUID()
                if existingTransactionIDs.contains(txId) { continue }
                let tx = Transaction(
                    id: txId,
                    amount: txBackup.amount,
                    date: txBackup.date,
                    note: txBackup.note,
                    type: TransactionType(rawValue: txBackup.type) ?? .expense,
                    incomeSource: txBackup.incomeSource.flatMap { IncomeSource(rawValue: $0) },
                    merchant: txBackup.merchant,
                    isRecurrent: txBackup.isRecurrent,
                    recurrenceFrequency: txBackup.recurrenceFrequencyRaw.flatMap { RecurrenceFrequency(rawValue: $0) },
                    recurrenceDivisor: txBackup.recurrenceDivisor,
                    account: txBackup.accountId.flatMap { accountMap[$0] },
                    category: txBackup.categoryId.flatMap { categoryMap[$0] },
                    financeKitTransactionId: txBackup.financeKitTransactionId,
                    finaryTransactionId: txBackup.finaryTransactionId,
                    creditedToManualAccountId: txBackup.creditedToManualAccountId.flatMap { UUID(uuidString: $0) },
                    debitedFromManualAccountId: txBackup.debitedFromManualAccountId.flatMap { UUID(uuidString: $0) },
                    bankTransactionStatus: txBackup.bankTransactionStatus,
                    creditorIban: txBackup.creditorIban,
                    isHidden: txBackup.isHidden,
                    ebBookingDateRaw: txBackup.ebBookingDateRaw,
                    ebValueDateRaw: txBackup.ebValueDateRaw,
                    ebTransactionDateRaw: txBackup.ebTransactionDateRaw,
                    ebEntryReferenceRaw: txBackup.ebEntryReferenceRaw,
                    ebTransactionIdRaw: txBackup.ebTransactionIdRaw,
                    ebReferenceNumber: txBackup.ebReferenceNumber,
                    ebApiNote: txBackup.ebApiNote,
                    ebResponseKeysSample: txBackup.ebResponseKeysSample
                )
                if let splitItems = txBackup.splitItems, !splitItems.isEmpty {
                    tx.category = nil
                    for splitBackup in splitItems {
                        let split = TransactionSplit(
                            id: UUID(uuidString: splitBackup.id) ?? UUID(),
                            amount: splitBackup.amount,
                            category: splitBackup.categoryId.flatMap { categoryMap[$0] },
                            transaction: tx
                        )
                        context.insert(split)
                    }
                }
                context.insert(tx)
                result.transactionsImported += 1
            }

            // 4. Règles auto
            for ruleBackup in backup.autoRules {
                let ruleId = UUID(uuidString: ruleBackup.id) ?? UUID()
                if existingRuleIDs.contains(ruleId) { continue }
                let rule = AutoCategorizationRule(
                    id: ruleId,
                    keyword: ruleBackup.keyword,
                    categoryId: UUID(uuidString: ruleBackup.categoryId) ?? UUID(),
                    isActive: ruleBackup.isActive,
                    sortOrder: ruleBackup.sortOrder
                )
                context.insert(rule)
                result.rulesImported += 1
            }

            // 5. Comptes Finary
            for faBackup in backup.finaryAccounts {
                if existingFinaryAccountIDs.contains(faBackup.id) { continue }
                let fa = FinaryAccount(
                    id: faBackup.id,
                    name: faBackup.name,
                    balance: faBackup.balance,
                    bankName: faBackup.bankName,
                    accountType: faBackup.accountType,
                    currencyCode: faBackup.currencyCode,
                    lastSyncedAt: faBackup.lastSyncedAt,
                    isHidden: faBackup.isHidden
                )
                fa.upnl = faBackup.upnl
                fa.buyingValue = faBackup.buyingValue
                context.insert(fa)
                result.finaryAccountsImported += 1
            }

            // 6. Snapshots portefeuille
            for snapBackup in backup.portfolioSnapshots {
                let signature = "\(Calendar.current.startOfDay(for: snapBackup.date).timeIntervalSince1970)|\(snapBackup.finaryTotal)|\(snapBackup.powensTotal)"
                if existingSnapshotSignatures.contains(signature) { continue }
                let snap = PortfolioSnapshot(
                    date: snapBackup.date,
                    finaryTotal: snapBackup.finaryTotal,
                    powensTotal: snapBackup.powensTotal
                )
                context.insert(snap)
                result.snapshotsImported += 1
            }

            // 6b. Snapshots épargne (courbe « Mon épargne »)
            for es in backup.epargneSnapshots ?? [] {
                let signature = "\(Calendar.current.startOfDay(for: es.date).timeIntervalSince1970)|\(es.total)"
                if existingEpargneSnapshotSignatures.contains(signature) { continue }
                let snap = EpargneSnapshot(date: es.date, total: es.total)
                context.insert(snap)
                result.epargneSnapshotsImported += 1
            }

            // 7. Comptes manuels + positions
            for maBackup in backup.manualInvestmentAccounts {
                let maId = UUID(uuidString: maBackup.id) ?? UUID()
                if existingManualAccountIDs.contains(maId) { continue }
                let ma = ManualInvestmentAccount(
                    id: maId,
                    name: maBackup.name,
                    isHidden: maBackup.isHidden,
                    createdAt: maBackup.createdAt,
                    updatedAt: maBackup.updatedAt
                )
                context.insert(ma)
                for posBackup in maBackup.positions {
                    let posId = UUID(uuidString: posBackup.id) ?? UUID()
                    if existingManualPositionIDs.contains(posId) { continue }
                    let pos = ManualInvestmentPosition(
                        id: posId,
                        symbol: posBackup.symbol,
                        name: posBackup.name,
                        quantity: posBackup.quantity,
                        purchasePrice: posBackup.purchasePrice,
                        purchaseDate: posBackup.purchaseDate,
                        currencyCode: posBackup.currencyCode,
                        account: ma
                    )
                    pos.lastPrice = posBackup.lastPrice
                    pos.lastPriceUpdatedAt = posBackup.lastPriceUpdatedAt
                    context.insert(pos)
                }
                result.manualAccountsImported += 1
            }

            // 8. Objectifs d'épargne
            for sgBackup in backup.savingsGoals ?? [] {
                let sgId = UUID(uuidString: sgBackup.id) ?? UUID()
                if existingSavingsGoalIDs.contains(sgId) { continue }
                let sg = SavingsGoal(
                    id: sgId,
                    name: sgBackup.name,
                    targetAmount: sgBackup.targetAmount,
                    currentAmount: sgBackup.currentAmount,
                    icon: sgBackup.icon,
                    colorHex: sgBackup.colorHex,
                    deadline: sgBackup.deadline,
                    createdAt: sgBackup.createdAt,
                    isCompleted: sgBackup.isCompleted
                )
                context.insert(sg)
                result.savingsGoalsImported += 1
            }

            // 9. Projet immo & épargne
            if let projet = backup.projet, importProjet(projet, into: context) {
                result.projetsImported += 1
            }

            try context.save()
            AppLogger.data.info("Import JSON terminé : \(result.summary)")
            return .success(result)
        } catch {
            context.rollback()
            AppLogger.data.error("Erreur import JSON : \(error.localizedDescription)")
            return .failure(error)
        }
    }

    /// Crée un contexte background dédié pour le container donné, vide les données existantes
    /// et importe le payload. Le contexte est créé ET utilisé sur le thread appelant —
    /// appelé exclusivement depuis `Task.detached` pour ne pas bloquer le thread principal.
    ///
    /// `ModelContainer` est `Sendable` → peut être capturé dans `Task.detached`.
    /// `ModelContext` n'est PAS `Sendable` → créé ici, jamais passé à travers les acteurs.
    static func importProfileInBackground(
        payload: BackupData,
        container: ModelContainer
    ) throws -> ImportResult {
        let bgContext = ModelContext(container)
        bgContext.autosaveEnabled = false
        clearAllModelData(in: bgContext)
        switch importBackupData(backup: payload, into: bgContext) {
        case .success(let r): return r
        case .failure(let e): throw e
        }
    }

    /// Aperçu léger d'un backup avant import — construit via JSONSerialization sans decoder complet.
    struct BackupPreview {
        let profileCount: Int
        let profileNames: [String]
        let totalTransactions: Int
        let exportDate: Date?
        /// Contenu du module Projet immo, ex. « Projet immo : 40 lignes de budget, 25 mouvements, 20 tâches ». `nil` s'il n'y est pas.
        var projet: String?
    }

    /// Module Projet immo d'un ou plusieurs profils d'une sauvegarde.
    private static func projetSummary(_ stores: [[String: Any]]) -> String? {
        let projets = stores.compactMap { $0["projet"] as? [String: Any] }
        guard !projets.isEmpty else { return nil }
        func count(_ key: String) -> Int { projets.reduce(0) { $0 + (($1[key] as? [Any])?.count ?? 0) } }
        return "Projet immo : \(count("lignes")) lignes de budget, \(count("mouvements")) mouvements, \(count("taches")) tâches"
    }

    /// Lit le contenu minimal d'un JSON de backup pour afficher un aperçu avant confirmation.
    /// Utilise JSONSerialization (rapide) — pas de décodage complet du backup.
    static func previewBackup(data: Data) -> BackupPreview? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let isoFormatter = ISO8601DateFormatter()
        let exportDate = (obj["exportDate"] as? String).flatMap { isoFormatter.date(from: $0) }

        // Format v2 multi-profils
        if let profiles = obj["profiles"] as? [[String: Any]],
           let stores = obj["profileStores"] as? [[String: Any]] {
            let names = profiles.compactMap { $0["name"] as? String }
            let txCount = stores.reduce(0) { sum, snap in
                guard let store = snap["store"] as? [String: Any],
                      let txs = store["transactions"] as? [Any] else { return sum }
                return sum + txs.count
            }
            return BackupPreview(profileCount: profiles.count, profileNames: names,
                                 totalTransactions: txCount, exportDate: exportDate,
                                 projet: projetSummary(stores.compactMap { $0["store"] as? [String: Any] }))
        }
        // Format v1/v2 mono-profil
        if let txs = obj["transactions"] as? [Any] {
            return BackupPreview(profileCount: 1, profileNames: [], totalTransactions: txs.count, exportDate: exportDate,
                                 projet: projetSummary([obj]))
        }
        return nil
    }

    struct ImportResult: Equatable {
        var transactionsImported = 0
        var accountsImported = 0
        var categoriesImported = 0
        var rulesImported = 0
        var finaryAccountsImported = 0
        var snapshotsImported = 0
        var epargneSnapshotsImported = 0
        var manualAccountsImported = 0
        var savingsGoalsImported = 0
        var projetsImported = 0
        /// > 0 seulement après une restauration v2 ; utilisé pour le libellé récapitulatif.
        var profilesRestored: Int = 0

        mutating func mergeCounts(from other: ImportResult) {
            transactionsImported += other.transactionsImported
            accountsImported += other.accountsImported
            categoriesImported += other.categoriesImported
            rulesImported += other.rulesImported
            finaryAccountsImported += other.finaryAccountsImported
            snapshotsImported += other.snapshotsImported
            epargneSnapshotsImported += other.epargneSnapshotsImported
            manualAccountsImported += other.manualAccountsImported
            savingsGoalsImported += other.savingsGoalsImported
            projetsImported += other.projetsImported
        }

        var summary: String {
            let parts = "\(transactionsImported) transactions, \(accountsImported) comptes, \(categoriesImported) catégories, \(rulesImported) règles, \(finaryAccountsImported) comptes Finary, \(snapshotsImported) snapshots portefeuille, \(epargneSnapshotsImported) snapshots épargne, \(manualAccountsImported) comptes manuels, \(savingsGoalsImported) objectifs" + (projetsImported > 0 ? ", projet immo" : "")
            if profilesRestored > 1 {
                return "\(profilesRestored) profils — \(parts)"
            }
            return parts
        }
    }
}
