import SwiftUI
import SwiftData
import Foundation

// MARK: - UserProfile

struct UserProfile: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var icon: String
    var colorHex: String
    var storeRelativePath: String
    var showBourse: Bool
    var showEpargne: Bool
    var showFinanceAssistant: Bool
    /// Carte « Projet immo & épargne » sur l'Accueil (le module reste accessible depuis Réglages › Outils).
    var showProjetImmo: Bool
    var savingsGoalPercent: Int
    /// Si non nil, les périodes « mois de salaire » suivent le jour enregistré pour ce profil (ex. compte joint → Perso).
    var salaryPeriodAnchorProfileId: UUID?

    init(
        id: UUID,
        name: String,
        icon: String,
        colorHex: String,
        storeRelativePath: String,
        showBourse: Bool = true,
        showEpargne: Bool = true,
        showFinanceAssistant: Bool = true,
        showProjetImmo: Bool = false,
        savingsGoalPercent: Int = 0,
        salaryPeriodAnchorProfileId: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.storeRelativePath = storeRelativePath
        self.showBourse = showBourse
        self.showEpargne = showEpargne
        self.showFinanceAssistant = showFinanceAssistant
        self.showProjetImmo = showProjetImmo
        self.savingsGoalPercent = savingsGoalPercent
        self.salaryPeriodAnchorProfileId = salaryPeriodAnchorProfileId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        icon = try c.decode(String.self, forKey: .icon)
        colorHex = try c.decode(String.self, forKey: .colorHex)
        storeRelativePath = try c.decode(String.self, forKey: .storeRelativePath)
        showBourse = try c.decodeIfPresent(Bool.self, forKey: .showBourse) ?? true
        showEpargne = try c.decodeIfPresent(Bool.self, forKey: .showEpargne) ?? true
        showFinanceAssistant = try c.decodeIfPresent(Bool.self, forKey: .showFinanceAssistant) ?? true
        showProjetImmo = try c.decodeIfPresent(Bool.self, forKey: .showProjetImmo) ?? false
        savingsGoalPercent = try c.decodeIfPresent(Int.self, forKey: .savingsGoalPercent) ?? 0
        salaryPeriodAnchorProfileId = try c.decodeIfPresent(UUID.self, forKey: .salaryPeriodAnchorProfileId)
    }

    static let defaultPerso = UserProfile(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: "Perso",
        icon: "person.fill",
        colorHex: "#34C759",
        storeRelativePath: "default.store"
    )

    static let legacyJoint = UserProfile(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
        name: "Joint",
        icon: "person.2.fill",
        colorHex: "#007AFF",
        storeRelativePath: "joint/default.store",
        showBourse: false,
        showEpargne: false,
        showFinanceAssistant: true,
        savingsGoalPercent: 0
    )
}

// MARK: - ProfileStore

final class ProfileStore {
    static let shared = ProfileStore()

    private let fileURL: URL
    private(set) var profiles: [UserProfile]
    private(set) var activeProfileId: UUID
    private let lock = NSRecursiveLock()

    private static let activeIdKey = "activeProfileId"

    init() {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            fatalError("applicationSupportDirectory introuvable")
        }
        let dir = appSupport.appendingPathComponent("BanquePerso", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("profiles.json")

        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([UserProfile].self, from: data),
           !decoded.isEmpty {
            profiles = decoded
        } else {
            profiles = Self.migrateFromLegacy()
        }

        if profiles.isEmpty {
            profiles = [UserProfile.defaultPerso]
        }

        SalaryDay.migrateGlobalSalaryDayIfNeeded(profiles: profiles)

        let savedId = UserDefaults.standard.string(forKey: Self.activeIdKey)
            .flatMap { UUID(uuidString: $0) }
        if let savedId, profiles.contains(where: { $0.id == savedId }) {
            activeProfileId = savedId
        } else {
            activeProfileId = profiles[0].id
        }

        save()
    }

    var activeProfile: UserProfile {
        lock.withLock {
            profiles.first { $0.id == activeProfileId } ?? profiles[0]
        }
    }

    func setActive(_ id: UUID) {
        lock.withLock {
            guard profiles.contains(where: { $0.id == id }) else { return }
            activeProfileId = id
            UserDefaults.standard.set(id.uuidString, forKey: Self.activeIdKey)
        }
    }

    func add(_ profile: UserProfile) {
        lock.withLock {
            profiles.append(profile)
            save()
        }
    }

    func update(_ profile: UserProfile) {
        lock.withLock {
            guard let idx = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
            profiles[idx] = profile
            save()
        }
    }

    func delete(_ profile: UserProfile) {
        lock.withLock {
            profiles.removeAll { $0.id == profile.id }

            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let baseDir = appSupport.appendingPathComponent("BanquePerso", isDirectory: true)
            let storeFile = baseDir.appendingPathComponent(profile.storeRelativePath)
            let parent = storeFile.deletingLastPathComponent()
            let baseName = storeFile.lastPathComponent
            try? FileManager.default.removeItem(at: storeFile)
            try? FileManager.default.removeItem(at: parent.appendingPathComponent(baseName + "-wal"))
            try? FileManager.default.removeItem(at: parent.appendingPathComponent(baseName + "-shm"))

            cleanUserDefaults(for: profile)
            cleanKeychain(for: profile)

            if profiles.isEmpty {
                let newDefault = UserProfile(
                    id: UUID(),
                    name: "Perso",
                    icon: "person.fill",
                    colorHex: "#34C759",
                    storeRelativePath: "profile_\(UUID().uuidString.prefix(8)).store"
                )
                profiles.append(newDefault)
            }

            if activeProfileId == profile.id {
                activeProfileId = profiles[0].id
                UserDefaults.standard.set(activeProfileId.uuidString, forKey: Self.activeIdKey)
            }

            save()
        }
    }

    /// Remplace entièrement la liste des profils et l’ID actif (restauration sauvegarde v2).
    func replaceAllProfiles(_ newProfiles: [UserProfile], activeId: UUID) {
        lock.withLock {
            guard !newProfiles.isEmpty else { return }
            let resolvedActive = newProfiles.contains(where: { $0.id == activeId }) ? activeId : newProfiles[0].id
            profiles = newProfiles
            activeProfileId = resolvedActive
            UserDefaults.standard.set(resolvedActive.uuidString, forKey: Self.activeIdKey)
            save()
        }
    }

    /// Supprime fichiers SwiftData + préférences / trousseau pour un profil, sans modifier `profiles`.
    func removeStoreFilesAndSecrets(for profile: UserProfile) {
        lock.withLock {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let baseDir = appSupport.appendingPathComponent("BanquePerso", isDirectory: true)
            let storeFile = baseDir.appendingPathComponent(profile.storeRelativePath)
            let parent = storeFile.deletingLastPathComponent()
            let baseName = storeFile.lastPathComponent
            try? FileManager.default.removeItem(at: storeFile)
            try? FileManager.default.removeItem(at: parent.appendingPathComponent(baseName + "-wal"))
            try? FileManager.default.removeItem(at: parent.appendingPathComponent(baseName + "-shm"))
            cleanUserDefaults(for: profile)
            cleanKeychain(for: profile)
        }
    }

    static func defaultsKey(_ base: String) -> String {
        "\(base)_\(shared.activeProfile.id.uuidString)"
    }

    static func defaultsKey(_ base: String, profileId: UUID) -> String {
        "\(base)_\(profileId.uuidString)"
    }

    /// Variante pour les moteurs de calcul : profil explicite, sinon profil actif.
    static func defaultsKey(_ base: String, optionalProfileId: UUID?) -> String {
        optionalProfileId.map { defaultsKey(base, profileId: $0) } ?? defaultsKey(base)
    }

    // MARK: - Private

    private func save() {
        if let data = try? JSONEncoder().encode(profiles) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private func cleanUserDefaults(for profile: UserProfile) {
        let pid = profile.id.uuidString
        let ud = UserDefaults.standard
        let allKeys = ud.dictionaryRepresentation().keys
        for key in allKeys where key.hasSuffix("_\(pid)") {
            ud.removeObject(forKey: key)
        }
    }

    private func cleanKeychain(for profile: UserProfile) {
        let pid = profile.id.uuidString
        _ = KeychainHelper.deleteEBAppId(profileId: pid)
        _ = KeychainHelper.deleteEBPrivateKey(profileId: pid)
        _ = KeychainHelper.deleteEBSessionId(profileId: pid)
        _ = KeychainHelper.deleteEBAccounts(profileId: pid)
        _ = KeychainHelper.deleteFinaryJWT(profileId: pid)
    }

    private static func migrateFromLegacy() -> [UserProfile] {
        var result: [UserProfile] = []
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let baseDir = appSupport.appendingPathComponent("BanquePerso", isDirectory: true)

        let persoStore = baseDir.appendingPathComponent("default.store")
        if FileManager.default.fileExists(atPath: persoStore.path) {
            result.append(.defaultPerso)
            migrateLegacyDefaults(from: "perso", to: UserProfile.defaultPerso.id.uuidString)
            migrateLegacyKeychain(from: "perso", to: UserProfile.defaultPerso.id.uuidString)
        }

        let jointStore = baseDir.appendingPathComponent("joint/default.store")
        if FileManager.default.fileExists(atPath: jointStore.path) {
            result.append(.legacyJoint)
            migrateLegacyDefaults(from: "joint", to: UserProfile.legacyJoint.id.uuidString)
            migrateLegacyKeychain(from: "joint", to: UserProfile.legacyJoint.id.uuidString)
        }

        if result.isEmpty {
            result.append(UserProfile(
                id: UUID(),
                name: "Perso",
                icon: "person.fill",
                colorHex: "#34C759",
                storeRelativePath: "default.store"
            ))
        }

        let legacyActiveRaw = UserDefaults.standard.string(forKey: "activeProfileKind")
        if legacyActiveRaw == "joint", let joint = result.first(where: { $0.storeRelativePath.contains("joint") }) {
            UserDefaults.standard.set(joint.id.uuidString, forKey: activeIdKey)
        } else if let first = result.first {
            UserDefaults.standard.set(first.id.uuidString, forKey: activeIdKey)
        }

        return result
    }

    private static func migrateLegacyDefaults(from oldSuffix: String, to newSuffix: String) {
        let ud = UserDefaults.standard
        let allKeys = ud.dictionaryRepresentation().keys
        let suffix = "_\(oldSuffix)"
        for key in allKeys where key.hasSuffix(suffix) {
            let base = String(key.dropLast(suffix.count))
            let newKey = "\(base)_\(newSuffix)"
            if ud.object(forKey: newKey) == nil {
                ud.set(ud.object(forKey: key), forKey: newKey)
            }
        }
    }

    private static func migrateLegacyKeychain(from oldSuffix: String, to newSuffix: String) {
        if let session = KeychainHelper.loadEBSessionId(profileId: oldSuffix) {
            _ = KeychainHelper.saveEBSessionId(session, profileId: newSuffix)
        }
        if let accounts = KeychainHelper.loadEBAccounts(profileId: oldSuffix) {
            _ = KeychainHelper.saveEBAccounts(accounts, profileId: newSuffix)
        }
    }
}

// MARK: - Transition changement de profil (ContentView)

enum ProfileContentTransition: Equatable {
    /// Aucune animation.
    case none
    /// Opacité + léger scale (réglages, accessibilité « réduire les animations »).
    case subtle
    /// Index profil qui augmente (ex. Perso → Joint) : entrée depuis la droite, sortie vers la gauche.
    case slideForward
    /// Index qui diminue : entrée depuis la gauche, sortie vers la droite.
    case slideBackward
}

extension ProfileContentTransition {
    var swiftUITransition: AnyTransition {
        switch self {
        case .none:
            return .identity
        case .subtle:
            return .opacity.combined(with: .scale(scale: 0.995))
        case .slideForward:
            return .asymmetric(
                insertion: .move(edge: .trailing),
                removal: .move(edge: .leading)
            )
        case .slideBackward:
            return .asymmetric(
                insertion: .move(edge: .leading),
                removal: .move(edge: .trailing)
            )
        }
    }
}

// MARK: - ProfileManager

enum SyncUIState: Equatable {
    case idle
    case syncing(progress: Double, message: String)
    case finished(imported: [ImportedTransactionSummary], skipped: Int)
    case error(String)
    case backupImporting(message: String, progress: Double? = nil)
    case backupImportFinished(result: BackupService.ImportResult, autoBackupFileName: String?)
}

@MainActor
@Observable
final class ProfileManager {
    var syncState: SyncUIState = .idle
    var activeProfile: UserProfile {
        didSet { store.setActive(activeProfile.id) }
    }
    var profiles: [UserProfile]

    /// Vrai après un import de backup si aucune connexion bancaire n'est active.
    /// Permet d'afficher une bannière de guidage post-import sur le dashboard.
    var postImportNeedsReconnect: Bool = false

    /// Page affichée pendant le swipe accueil (avant `ScrollPhase.idle` / `switchToImmediate`). `nil` ⇒ chrome = `activeProfile`.
    /// Met à jour pilules + tab bar (Bourse, id recherche) sans provoquer le gros travail du switch de données.
    private(set) var homePagerChromeProfileId: UUID?

    /// Profil pour l’apparence de la tab bar et des pilules (suit le pager sous le doigt).
    var profileForTabBarChrome: UserProfile {
        if let id = homePagerChromeProfileId, let p = profiles.first(where: { $0.id == id }) {
            return p
        }
        return activeProfile
    }

    /// Appelé depuis `ProfileHomeHorizontalPager` quand la page visible change.
    func setHomePagerChromeProfileIdForSwipe(_ id: UUID?) {
        if homePagerChromeProfileId == id { return }
        homePagerChromeProfileId = id
    }

    /// Après pastille / switch effectif : le chrome suit `activeProfile`.
    func clearHomePagerChromeProfileOverride() {
        if homePagerChromeProfileId == nil { return }
        var txn = SwiftUI.Transaction()
        txn.disablesAnimations = true
        withTransaction(txn) {
            homePagerChromeProfileId = nil
        }
    }

    @ObservationIgnored private let store: ProfileStore
    private let shouldRecoverStoresOnInit: Bool
    @ObservationIgnored private var recoveredStoreProfiles: Set<UUID> = []
    /// Cache des ModelContainers ouverts. Limité à `maxCachedContainers` entrées (LRU).
    @ObservationIgnored private var containers: [UUID: ModelContainer] = [:]
    /// Ordre d'accès (plus récent en dernier) pour la politique LRU.
    @ObservationIgnored private var containerAccessOrder: [UUID] = []
    /// Ancienne limite LRU (3) : avec un TabView par profil, chaque profil doit garder son ModelContainer
    /// tant qu’il existe — sinon éviction + @Query = crash ou données incohérentes.
    @ObservationIgnored private let baseDir: URL
    /// Style de transition appliqué au prochain changement d’`activeProfile` (lu par `ContentView().transition`).
    private(set) var nextContentTransition: ProfileContentTransition = .subtle

    var profileViewTransition: AnyTransition {
        nextContentTransition.swiftUITransition
    }

    init() {
        let ud = UserDefaults.standard
        let attempted = ud.bool(forKey: "bootstrapAttempted")
        let completed = ud.bool(forKey: "bootstrapCompleted")
        shouldRecoverStoresOnInit = attempted && !completed
        // ⚠️ Ne PAS armer la sentinelle ici : init tourne à CHAQUE lancement du process, y
        // compris les cold-launch en arrière-plan (BGTask) et le prewarming iOS, où aucune UI
        // n'apparaît. `bootstrapCompleted` resterait alors false, et le lancement normal
        // suivant mettrait en quarantaine des stores parfaitement sains (« profils à zéro »).
        // La sentinelle est armée dans containerFor(), juste avant l'ouverture SwiftData réelle.

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        baseDir = appSupport.appendingPathComponent("BanquePerso", isDirectory: true)
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)

        store = ProfileStore.shared
        profiles = store.profiles
        activeProfile = store.activeProfile
    }

    /// Profil dont on lit le jour de salaire pour les périodes (ancre explicite, ou Joint historique → Perso).
    func salaryPeriodSourceProfileId(for profile: UserProfile) -> UUID {
        if let anchor = profile.salaryPeriodAnchorProfileId,
           anchor != profile.id,
           profiles.contains(where: { $0.id == anchor }) {
            return anchor
        }
        if profile.id == UserProfile.legacyJoint.id,
           profiles.contains(where: { $0.id == UserProfile.defaultPerso.id }) {
            return UserProfile.defaultPerso.id
        }
        // Profil « joint » (nom) sans UUID legacy : aligner les périodes sur Perso si présent.
        if profile.id != UserProfile.defaultPerso.id,
           profiles.contains(where: { $0.id == UserProfile.defaultPerso.id }),
           profile.name.range(of: "joint", options: [.caseInsensitive, .diacriticInsensitive]) != nil {
            return UserProfile.defaultPerso.id
        }
        // Dossier de store « joint » (ex. joint/default.store) : périodes alignées sur Perso.
        if profile.id != UserProfile.defaultPerso.id,
           profiles.contains(where: { $0.id == UserProfile.defaultPerso.id }),
           profile.storeRelativePath.range(of: "joint", options: .caseInsensitive) != nil {
            return UserProfile.defaultPerso.id
        }
        return profile.id
    }

    /// Jour du salaire effectif pour les vues (périodes, graphiques, etc.).
    func effectiveSalaryDay(for profile: UserProfile? = nil) -> Int {
        let p = profile ?? activeProfile
        let sourceId = salaryPeriodSourceProfileId(for: p)
        return SalaryDay.read(for: sourceId)
    }

    /// Profil dont on lit les transactions pour **détecter** les dates de salaire (même logique que l’accueil Perso).
    func salaryPeriodDetectionProfile(for profile: UserProfile? = nil) -> UserProfile {
        let p = profile ?? activeProfile
        let id = salaryPeriodSourceProfileId(for: p)
        return profiles.first { $0.id == id } ?? p
    }

    /// True si les périodes suivent un autre profil (ex. joint → Perso) pour la détection / jour de salaire.
    var isActiveProfileSalaryPeriodAnchoredElsewhere: Bool {
        salaryPeriodSourceProfileId(for: activeProfile) != activeProfile.id
    }

    var activeContainer: ModelContainer {
        containerFor(activeProfile)
    }

    /// Sentinelle crash-loop armée une seule fois par session, au premier accès container du
    /// flux UI (pas au lancement du process — voir init). Si l'ouverture SwiftData crashe,
    /// le prochain lancement verra attempted && !completed et déclenchera la quarantaine.
    private var bootstrapSentinelArmed = false

    func containerFor(_ profile: UserProfile) -> ModelContainer {
        if !bootstrapSentinelArmed {
            bootstrapSentinelArmed = true
            UserDefaults.standard.set(true, forKey: "bootstrapAttempted")
            UserDefaults.standard.set(false, forKey: "bootstrapCompleted")
        }
        // Cache hit : mettre à jour l'ordre d'accès LRU
        if let existing = containers[profile.id] {
            touchLRU(profile.id)
            return existing
        }
        // Cache miss : créer le container
        let storeFile = baseDir.appendingPathComponent(profile.storeRelativePath)
        let dir = storeFile.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if shouldRecoverStoresOnInit, !recoveredStoreProfiles.contains(profile.id) {
            Self.quarantineStoreFiles(storeFile: storeFile)
            recoveredStoreProfiles.insert(profile.id)
        }
        let container = Self.makeContainer(storeFile: storeFile)
        containers[profile.id] = container
        containerAccessOrder.append(profile.id)
        removeOrphanContainersIfNeeded()
        return container
    }

    /// Déplace l'UUID en fin de liste d'accès (= le plus récemment utilisé).
    private func touchLRU(_ id: UUID) {
        containerAccessOrder.removeAll { $0 == id }
        containerAccessOrder.append(id)
    }

    /// Supprime uniquement les conteneurs dont le profil n’existe plus (ex. suppression sans nettoyage).
    /// On n’évite plus les profils actifs par quota : N profils ⇒ jusqu’à N stores ouverts (Accueil multi-dashboard).
    private func removeOrphanContainersIfNeeded() {
        let validIds = Set(profiles.map(\.id))
        let orphans = containers.keys.filter { !validIds.contains($0) }
        for id in orphans {
            containers.removeValue(forKey: id)
            containerAccessOrder.removeAll { $0 == id }
        }
    }

    func addProfile(_ profile: UserProfile) {
        store.add(profile)
        profiles = store.profiles
    }

    func updateProfile(_ profile: UserProfile) {
        store.update(profile)
        profiles = store.profiles
        if activeProfile.id == profile.id {
            activeProfile = profile
        }
    }

    func deleteProfile(_ profile: UserProfile) {
        DashboardViewModel.releaseRetainedViewModel(forProfileId: profile.id)
        containers.removeValue(forKey: profile.id)
        containerAccessOrder.removeAll { $0 == profile.id }
        store.delete(profile)
        profiles = store.profiles
        homePagerChromeProfileId = nil
        activeProfile = store.activeProfile
    }

    func switchTo(_ profile: UserProfile, transition: ProfileContentTransition = .subtle) {
        guard profiles.contains(where: { $0.id == profile.id }) else { return }
        guard activeProfile.id != profile.id else { return }
        nextContentTransition = transition
        withAnimation(AppMotion.profileSwitchSpring) {
            activeProfile = profile
        }
        // Ne pas couper le chrome avant le changement d’`activeProfile` (évite un “retour” visuel).
        if homePagerChromeProfileId != nil, homePagerChromeProfileId != profile.id {
            var txn = SwiftUI.Transaction()
            txn.disablesAnimations = true
            withTransaction(txn) {
                homePagerChromeProfileId = nil
            }
        }
    }

    /// Switch immédiat sans animation ContentView — l'animation est gérée localement dans DashboardView.
    func switchToImmediate(_ profile: UserProfile) {
        guard profiles.contains(where: { $0.id == profile.id }) else { return }
        guard activeProfile.id != profile.id else { return }
        nextContentTransition = .none
        activeProfile = profile
        // Réconcilier override et active :
        // si l'override pointe déjà vers le bon profil (cas du swipe),
        // on ne le vide pas sinon on provoque un micro-sacc en fin d'animation.
        // si l'override pointe sur un autre profil (cas d'un désalignement),
        // on le vide avec animations désactivées.
        if let overrideId = homePagerChromeProfileId, overrideId != profile.id {
            var txn = SwiftUI.Transaction()
            txn.disablesAnimations = true
            withTransaction(txn) {
                homePagerChromeProfileId = nil
            }
        }
    }

    /// Switch immédiat à la fin du swipe accueil.
    /// On désactive les animations implicites pour éviter le micro-sacc de la pastille lors de la “réconciliation” finale.
    func switchToImmediateFromSwipe(_ profile: UserProfile) {
        guard profiles.contains(where: { $0.id == profile.id }) else { return }
        guard activeProfile.id != profile.id else { return }
        nextContentTransition = .none

        var txn = SwiftUI.Transaction()
        txn.disablesAnimations = true
        withTransaction(txn) {
            activeProfile = profile
        }

        // Si l'override pointe sur un autre profil, alors on le coupe pour rester cohérent.
        if let overrideId = homePagerChromeProfileId, overrideId != profile.id {
            var txn2 = SwiftUI.Transaction()
            txn2.disablesAnimations = true
            withTransaction(txn2) {
                homePagerChromeProfileId = nil
            }
        }
    }

    /// Restauration JSON v2 : remplace les profils, réutilise les containers existants et importe les blocs `store`.
    ///
    /// **Principe fondamental** : ne jamais supprimer un fichier SQLite dont un ModelContainer est encore ouvert.
    /// SwiftUI retient le container via .modelContainer() jusqu'au prochain re-render — supprimer les WAL/SHM
    /// pendant ce laps de temps provoque SQLite 6922 IOERR_FSTAT.
    ///
    /// **Stratégie** : `BackupService.resolveProfileMappings` résout la correspondance backup→profil existant
    /// en 3 niveaux (UUID / chemin / position). Seuls les profils vraiment nouveaux créent un store neuf.
    ///
    /// **Transactionnel** : tous les payloads sont validés AVANT de toucher aux données. Si un profil manque,
    /// on lève une erreur sans avoir vidé aucun store.
    ///
    /// **Suppression des orphelins** : différée après `activeProfile = ...` pour que SwiftUI ait transitionné.
    func applyFullAppBackup(_ backup: BackupService.FullAppBackup) async throws -> BackupService.ImportResult {
        guard !backup.profiles.isEmpty else {
            throw BackupService.ImportError.corruptedData("aucun profil dans la sauvegarde")
        }

        DashboardViewModel.releaseAllRetainedViewModels()

        // Index des payloads par UUID backup
        var storesById: [UUID: BackupService.BackupData] = [:]
        for snap in backup.profileStores { storesById[snap.profileId] = snap.store }

        // ── Validation upfront : tous les profils doivent avoir un payload ──────────────────
        // Si un profil manque on lève avant d'avoir vidé quoi que ce soit (pas de perte partielle).
        for bp in backup.profiles {
            guard storesById[bp.id] != nil else {
                throw BackupService.ImportError.corruptedData(
                    "données manquantes pour le profil « \(bp.name) » dans la sauvegarde"
                )
            }
        }

        // ── Résolution pure (testable, sans effets de bord) ──────────────────────────────────
        let existingProfiles = profiles
        let existingContainers = containers
        let resolutions = BackupService.resolveProfileMappings(
            backupProfiles: backup.profiles,
            existingProfiles: existingProfiles
        )

        // ── Résolution des containers (effets de bord : LRU, FileManager) ────────────────────
        struct ContainerMapping {
            let finalProfile: UserProfile
            let backupProfileId: UUID
            let container: ModelContainer
        }

        var usedExistingIds = Set<UUID>()
        var containerMappings: [ContainerMapping] = []
        containerMappings.reserveCapacity(resolutions.count)

        for res in resolutions {
            let container: ModelContainer
            if let reuse = res.reusingProfile, let c = existingContainers[reuse.id] {
                usedExistingIds.insert(reuse.id)
                if reuse.id != res.finalProfile.id {
                    // UUID changé (niveau 2 ou 3) : rebaser le cache LRU sur le nouvel UUID
                    containers.removeValue(forKey: reuse.id)
                    containerAccessOrder.removeAll { $0 == reuse.id }
                }
                container = c
            } else {
                // Nouveau store : aucun container existant → sûr de supprimer les fichiers
                let storeFile = baseDir.appendingPathComponent(res.finalProfile.storeRelativePath)
                let parent = storeFile.deletingLastPathComponent()
                let baseName = storeFile.lastPathComponent
                try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: storeFile)
                try? FileManager.default.removeItem(at: parent.appendingPathComponent(baseName + "-wal"))
                try? FileManager.default.removeItem(at: parent.appendingPathComponent(baseName + "-shm"))
                container = Self.makeContainer(storeFile: storeFile)
            }
            // Pré-remplir containers[] AVANT activeProfile = ... : cache hit garanti au prochain re-render
            containers[res.finalProfile.id] = container
            if !containerAccessOrder.contains(res.finalProfile.id) {
                containerAccessOrder.append(res.finalProfile.id)
            }
            containerMappings.append(ContainerMapping(
                finalProfile: res.finalProfile,
                backupProfileId: res.backupProfileId,
                container: container
            ))
        }

        // ── Mettre à jour activeProfile — containers[] est complet → cache hit garanti ───────
        let finalProfiles = containerMappings.map(\.finalProfile)
        let resolvedActive = finalProfiles.contains(where: { $0.id == backup.activeProfileId })
            ? backup.activeProfileId : finalProfiles[0].id
        store.replaceAllProfiles(finalProfiles, activeId: resolvedActive)
        profiles = store.profiles
        homePagerChromeProfileId = nil
        activeProfile = store.activeProfile   // re-render SwiftUI : containers[] déjà rempli

        // ── Supprimer les orphelins APRÈS le switch SwiftUI ──────────────────────────────────
        let orphans = existingProfiles.filter { !usedExistingIds.contains($0.id) }
        if !orphans.isEmpty {
            Task { @MainActor [weak self] in
                guard let self else { return }
                await Task.yield()  // laisser SwiftUI appliquer le nouveau .modelContainer()
                for p in orphans { self.store.removeStoreFilesAndSecrets(for: p) }
            }
        }

        // ── Importer les données sur des contextes background dédiés ─────────────────────────
        // Chaque profil est importé dans un Task.detached → le thread principal reste libre.
        // ModelContainer est Sendable → peut être capturé. ModelContext est créé à l'intérieur
        // du Task.detached pour rester sur le bon thread.
        var aggregate = BackupService.ImportResult()
        let total = containerMappings.count
        for (index, mapping) in containerMappings.enumerated() {
            let storePayload = storesById[mapping.backupProfileId]!  // validé en amont
            let profileName = mapping.finalProfile.name
            let container = mapping.container

            let progress: Double? = total > 1 ? Double(index) / Double(total) : nil
            syncState = .backupImporting(
                message: total > 1
                    ? "Profil \(index + 1)/\(total) — \(profileName)…"
                    : "Import des données…",
                progress: progress
            )

            let part = try await Task.detached(priority: .userInitiated) {
                try BackupService.importProfileInBackground(payload: storePayload, container: container)
            }.value

            aggregate.mergeCounts(from: part)
            AppLogger.data.info("Profil « \(profileName) » importé : \(part.summary)")
        }
        aggregate.profilesRestored = finalProfiles.count
        AppLogger.data.info("Restauration multi-profils : \(aggregate.summary)")
        return aggregate
    }

    /// Offset de départ pour l'animation d'entrée du prochain DashboardView après un switch.
    /// Non-published : lu une seule fois dans onAppear du nouveau DashboardView.
    var pendingEntryOffset: CGFloat = 0

    static func makeContainer(storeFile: URL) -> ModelContainer {
        do {
            return try ModelContainer(
                for: Transaction.self,
                    TransactionSplit.self,
                    Category.self,
                    Account.self,
                    FinaryAccount.self,
                    AutoCategorizationRule.self,
                    PortfolioSnapshot.self,
                    EpargneSnapshot.self,
                    ManualInvestmentAccount.self,
                    ManualInvestmentPosition.self,
                    SavingsGoal.self,
                    ProjetLigneBudget.self,
                    ProjetMouvementEpargne.self,
                    ProjetReglages.self,
                    ProjetTache.self,
                configurations: ModelConfiguration(url: storeFile)
            )
        } catch {
            AppLogger.data.error("ModelContainer init failed: \(error.localizedDescription)")

            // Retry without deleting — the error may be transient
            if let retried = try? ModelContainer(
                for: Transaction.self,
                    TransactionSplit.self,
                    Category.self,
                    Account.self,
                    FinaryAccount.self,
                    AutoCategorizationRule.self,
                    PortfolioSnapshot.self,
                    EpargneSnapshot.self,
                    ManualInvestmentAccount.self,
                    ManualInvestmentPosition.self,
                    SavingsGoal.self,
                    ProjetLigneBudget.self,
                    ProjetMouvementEpargne.self,
                    ProjetReglages.self,
                    ProjetTache.self,
                configurations: ModelConfiguration(url: storeFile)
            ) {
                return retried
            }

            AppLogger.data.warning("Quarantining potentially corrupt database at \(storeFile.path)")
            quarantineStoreFiles(storeFile: storeFile)
            if let recovered = try? ModelContainer(
                for: Transaction.self,
                    TransactionSplit.self,
                    Category.self,
                    Account.self,
                    FinaryAccount.self,
                    AutoCategorizationRule.self,
                    PortfolioSnapshot.self,
                    EpargneSnapshot.self,
                    ManualInvestmentAccount.self,
                    ManualInvestmentPosition.self,
                    SavingsGoal.self,
                    ProjetLigneBudget.self,
                    ProjetMouvementEpargne.self,
                    ProjetReglages.self,
                    ProjetTache.self,
                configurations: ModelConfiguration(url: storeFile)
            ) {
                return recovered
            }
            AppLogger.data.error("Impossible de créer le ModelContainer pour \(storeFile.path) — fallback en mémoire")
            do {
                return try ModelContainer(
                    for: Transaction.self, TransactionSplit.self, Category.self, Account.self, FinaryAccount.self,
                         AutoCategorizationRule.self, PortfolioSnapshot.self, EpargneSnapshot.self,
                         ManualInvestmentAccount.self, ManualInvestmentPosition.self, SavingsGoal.self,
                         ProjetLigneBudget.self, ProjetMouvementEpargne.self, ProjetReglages.self, ProjetTache.self,
                    configurations: ModelConfiguration(isStoredInMemoryOnly: true)
                )
            } catch {
                AppLogger.data.error("Fallback in-memory ModelContainer échoué : \(error)")
                fatalError("Impossible de créer un ModelContainer in-memory : \(error)")
            }
        }
    }

    private static func quarantineStoreFiles(storeFile: URL) {
        let fm = FileManager.default
        let ts = Int(Date().timeIntervalSince1970)
        let base = storeFile.deletingPathExtension().lastPathComponent
        let dir = storeFile.deletingLastPathComponent()
        let backupDir = dir.appendingPathComponent("crash-backups", isDirectory: true)
        try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)

        let files: [URL] = [
            storeFile,
            dir.appendingPathComponent(storeFile.lastPathComponent + "-wal"),
            dir.appendingPathComponent(storeFile.lastPathComponent + "-shm")
        ]
        for file in files where fm.fileExists(atPath: file.path) {
            let backupName = "\(base)-\(ts)-\(file.lastPathComponent)"
            let dest = backupDir.appendingPathComponent(backupName)
            try? fm.moveItem(at: file, to: dest)
        }
    }
}

extension ProfileManager {
    /// Contexte SwiftData pour calculer les dates de salaire détectées (profil source si ancré, sinon actif).
    @MainActor
    var modelContextForSalaryPeriodDetection: ModelContext {
        containerFor(salaryPeriodDetectionProfile()).mainContext
    }
}

// MARK: - App

@main
struct BanquePersoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var profileManager = ProfileManager()
    @StateObject private var lockManager = AppLockManager()
    @StateObject private var ebCallbackHandler = EnableBankingCallbackHandler()
    @StateObject private var networkMonitor = NetworkMonitor.shared
    /// Déjà celles du profil actif : sinon l'app s'affichait d'abord en vert, puis se reconstruisait avec le bon thème.
    @State private var profilePreferences: ProfilePreferences = {
        let preferences = ProfilePreferences()
        preferences.load(for: ProfileStore.shared.activeProfile.id)
        return preferences
    }()
    @State private var appEventBus = AppEventBus.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var navigationState = NavigationState()
    @State private var hasBeenActiveOnce = false
    @State private var hasGoneToBackground = false
    @State private var isOpening = CurveDesign.isActive
    /// Déjà déverrouillé, mais iOS montre encore la coche de Face ID (près d'une seconde) : ne pas remasquer l'accueil.
    @State private var isUnlocking = false
    private var showsOpening: Bool { CurveDesign.isActive && onboardingDone && (isOpening || lockManager.isLocked) }
    // hasLockedOnLaunch est maintenant géré dans AppLockManager (évite la race condition Face ID)
    @State private var shouldReturnToHomeOnNextActive = false
    @State private var onboardingDone: Bool = {
        if UserDefaults.standard.bool(forKey: UserDefaultsKeys.onboardingCompleted) { return true }
        #if DEBUG
        if DemoDataSeeder.isEnabled { return true }
        #endif
        // Utilisateurs existants : profil non-default ou plusieurs profils → passer l'onboarding
        let profiles = ProfileStore.shared.profiles
        if profiles.count > 1 || profiles.first?.name != "Perso" {
            UserDefaults.standard.set(true, forKey: UserDefaultsKeys.onboardingCompleted)
            return true
        }
        return false
    }()

    var body: some Scene {
        WindowGroup {
            AppThemeWrapper(prefs: profilePreferences) {
            ZStack {
                    AppDesign.background.ignoresSafeArea()

                    ContentView()
                        .modelContainer(profileManager.activeContainer)
                        .background(AppDesign.background.ignoresSafeArea())
                        .onOpenURL { url in
                            ebCallbackHandler.handleCallback(url: url, container: profileManager.activeContainer)
                        }
                        .sheet(isPresented: $ebCallbackHandler.isShowingAccountSelection) {
                            EBAccountSelectionView(
                                accounts: ebCallbackHandler.pendingAccountsForSelection,
                                onConfirm: { selectedUids in
                                    ebCallbackHandler.confirmSelection(
                                        includedUids: selectedUids,
                                        container: profileManager.activeContainer
                                    )
                                }
                            )
                        }
                        .onAppear {
                            UserDefaults.standard.set(true, forKey: "bootstrapCompleted")
                            ebCallbackHandler.onSuccess = {
                                navigationState.navigateToHome()
                            }
                            let container = profileManager.activeContainer
                            profilePreferences.load(for: profileManager.activeProfile.id)
                            Task { await StartupManager.shared.performInitialSetup(container: container) }
                            // Fournir les containers existants au BGTask de sync pour éviter de créer
                            // un second ModelContainer sur le même fichier SQLite (→ quarantaine du store).
                            BackgroundTransactionSyncManager.shared.containerProvider = { [profileManager] profile in
                                profileManager.containerFor(profile)
                            }
                        }
                        .onChange(of: profileManager.activeProfile.id) { _, newId in
                            profilePreferences.load(for: newId)
                        }
                // Affichage en courbe : l'ouverture sert aussi d'écran de verrouillage.
                if showsOpening {
                    CurveOpening(theme: profilePreferences.currentTheme, lockManager: lockManager) {
                        isUnlocking = scenePhase == .inactive
                        isOpening = false
                    }
                    // Cache tout de suite les comptes, sans fondu.
                    .transition(.identity)
                    .zIndex(999)
                } else if lockManager.isLocked {
                    LockScreenView(lockManager: lockManager)
                        .transition(.opacity)
                        .zIndex(999)
                }
                if hasBeenActiveOnce && hasGoneToBackground && !showsOpening && !isUnlocking {
                    AppPrivacyOverlay()
                        .ignoresSafeArea()
                        .zIndex(998)
                        .opacity(scenePhase == .active ? 0 : 1)
                        .animation(AppMotion.scenePhaseIn, value: scenePhase)
                        .allowsHitTesting(scenePhase != .active)
                }
            }
            // Fourni au ZStack entier : LockScreenView / AppPrivacyOverlay sont des frères de ContentView
            // et n’héritent pas des .environmentObject appliqués uniquement sur ContentView (crash EnvironmentObject.error()).
            .environment(navigationState)
            .environment(\.locale, Locale(identifier: "fr_FR"))
            .environment(appEventBus)
            .environment(profileManager)
            .environment(profilePreferences)
            .environmentObject(lockManager)
            .environmentObject(ebCallbackHandler)
            .environmentObject(networkMonitor)
            .animation(AppMotion.lockScreen, value: lockManager.isLocked)
            .animation(AppMotion.scenePhase, value: scenePhase)
            .fullScreenCover(isPresented: .init(
                get: { !onboardingDone },
                set: { if !$0 { onboardingDone = true } }
            )) {
                OnboardingRootView {
                    onboardingDone = true
                    profilePreferences.load(for: profileManager.activeProfile.id)
                }
                .environment(profileManager)
                .environment(profilePreferences)
                .environment(navigationState)
                .environment(\.locale, Locale(identifier: "fr_FR"))
            }
            // Verrouillé au retour dans l'app : même ouverture après Face ID.
            .onChange(of: lockManager.isLocked) { _, isLocked in
                if isLocked, CurveDesign.isActive { isOpening = true }
            }
            .onChange(of: scenePhase) { _, phase in
                isUnlocking = false
                if phase == .active {
                    hasBeenActiveOnce = true
                } else if phase == .background {
                    hasGoneToBackground = true
                    shouldReturnToHomeOnNextActive = true
                }
                lockManager.handleScenePhase(phase)
                if phase == .active {
                    if shouldReturnToHomeOnNextActive, !navigationState.suppressForegroundNavigateToHome {
                        navigationState.navigateToHome()
                    }
                    shouldReturnToHomeOnNextActive = false
                    StartupManager.shared.handleActiveScene()
                    lockManager.lockOnLaunchIfNeeded()
                } else if phase == .background {
                    navigationState.resetSheets()
                    StartupManager.shared.handleBackgroundScene()
                }
            }
            }
        }
    }
}

private struct AppThemeWrapper<Content: View>: View {
    var prefs: ProfilePreferences
    @ViewBuilder let content: () -> Content

    var body: some View {
        @Bindable var bindablePrefs = prefs
        content()
            .id("theme-\(bindablePrefs.themeRaw)-\(bindablePrefs.appearanceMode)")
            .preferredColorScheme(bindablePrefs.colorScheme)
            .tint(bindablePrefs.currentTheme.accent)
    }
}

/// Overlay de confidentialité affiché quand l'app passe en arrière-plan.
/// Utilise l'icône colorée correspondant au thème actif (pas l'AppIconDisplay vert fixe).
private struct AppPrivacyOverlay: View {
    @Environment(ProfilePreferences.self) private var prefs

    var body: some View {
        let theme = prefs.currentTheme
        // Icône générée pour le thème courant (AlternateIcons/AppIcon-{theme}@2x.png)
        // Pour Forêt : AppIconDisplay (icône d'origine). Pour les autres : AppIcon-{rawValue}.
        let iconName = theme == .foret ? "AppIconDisplay" : "AppIcon-\(theme.rawValue)"
        ZStack {
            theme.accentFill.ignoresSafeArea()
            if CurveDesign.isActive {
                // La même pièce que l'ouverture et l'écran de verrouillage, qui suivent souvent.
                Image("LaunchCoin")
            } else {
            Group {
                if let uiImage = UIImage(named: iconName) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                } else {
                    // Fallback : AppIconDisplay si l'image n'est pas trouvée dans le bundle
                    Image("AppIconDisplay")
                        .resizable()
                        .scaledToFit()
                }
            }
            .frame(width: 120, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
            }
        }
    }
}
