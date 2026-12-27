import SwiftUI
import SwiftData

// MARK: - Types privés

private enum DiagnosticsBankStatusFilter: String, CaseIterable, Identifiable {
    case all = "Tout"
    case book = "BOOK"
    case pending = "PDNG/OTHR"
    case pendingPdng = "PDNG"
    case pendingOthr = "OTHR"
    var id: String { rawValue }
}

private struct CategorySuggestionExplanation: Equatable {
    var applicable: Bool
    var preferHistoryCategoryReason: String
    var needleKey: String
    var strictMatched: Bool
    var keyMatched: Bool
    var bestFuzzyScore: Double?
    var acceptedByFuzzyThreshold: Bool?
    var suggestedCategoryName: String
    var historySampleCount: Int
}

private struct PendingToBookMatchItem {
    var pending: Transaction
    var pendingTitle: String
    var pendingAmountLabel: String
    var pendingStatusLabel: String
    var booked: BookedMatch?
}

private struct BookedMatch {
    var tx: Transaction
    var dateLabel: String
    var title: String
}

private struct PendingToBookReconciliation {
    var pendingCount: Int
    var totalPendingCount: Int
    var matchedCount: Int
    var sample: [PendingToBookMatchItem]
}

private struct DuplicatePair: Identifiable {
    let id = UUID()
    let tx1: Transaction
    let tx2: Transaction
}

private enum HealthScore {
    case good(String)
    case warning(String)
    case issue(String)
    case loading

    var color: Color {
        switch self {
        case .good:    return AppDesign.emerald
        case .warning: return AppDesign.orange
        case .issue:   return AppDesign.rose
        case .loading: return AppDesign.captionColor
        }
    }
    var icon: String {
        switch self {
        case .good:    return "checkmark.shield.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .issue:   return "xmark.shield.fill"
        case .loading: return "shield"
        }
    }
    var label: String {
        switch self {
        case .good(let s), .warning(let s), .issue(let s): return s
        case .loading: return "Calcul en cours…"
        }
    }
}

// MARK: - Vue principale

struct TransactionsDiagnosticsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppEventBus.self) private var appEventBus
    @Environment(ProfileManager.self) private var profileManager
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query(sort: \AutoCategorizationRule.sortOrder) private var autoRules: [AutoCategorizationRule]

    // Explorer
    @State private var statusFilter: DiagnosticsBankStatusFilter = .pending
    @State private var searchText = ""
    @State private var selectedCategoryId: UUID?
    @State private var results: [Transaction] = []
    @State private var isLoadingResults = false

    // Catégorisation
    @State private var selectedTx: Transaction?
    @State private var explanation: CategorySuggestionExplanation?
    @State private var explanationIsLoading = false

    // Réconciliation PDNG → BOOK
    @State private var reconciliation: PendingToBookReconciliation?
    @State private var reconciliationIsLoading = false
    @State private var showAllPendingTransitions = false
    @State private var allPendingTransitionItems: [PendingToBookMatchItem] = []
    @State private var allPendingTransitionsLoading = false

    // Liens manuels
    @State private var customEquivalences: [CustomLabelEquivalence] = []
    @State private var pendingToLink: Transaction?

    // Historique des syncs (feature 2)
    @State private var syncHistory: [SyncHistoryEntry] = []

    // Doublons (feature 3)
    @State private var detectedDuplicates: [DuplicatePair] = []
    @State private var isDuplicatesLoading = false

    // Score de santé (feature 4)
    @State private var healthScore: HealthScore = .loading

    // Transactions orphelines (feature 7)
    @State private var orphanTransactions: [Transaction] = []
    @State private var isOrphansLoading = false

    // Feature : Force sync
    @State private var isSyncing = false
    @State private var syncFeedback: String?

    // Feature : Correction catégorie
    @State private var categoryPickerTx: Transaction?

    private var profileId: UUID { profileManager.activeProfile.id }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            List {
                healthScoreSection
                syncStatusSection
                syncHistorySection
                pendingTransitionsSection
                if !customEquivalences.isEmpty {
                    manualLinksSection
                }
                duplicatesSection
                orphansSection
                autoRulesSection
                exploreSection
                if selectedTx != nil {
                    categorizationSection
                }
            }
            .appListStyle()
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .navigationTitle("Diagnostics")
            .appPageHeader()
            .tint(AppDesign.accent)
        }
        .task {
            await refreshDiagnosticsData()
        }
        .onChange(of: appEventBus.transactionsChangedToken) {
            Task { await refreshDiagnosticsData() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("EnableBankingCategorizationDidUpdate"))) { _ in
            Task { await refreshDiagnosticsData() }
        }
        .onChange(of: profileManager.activeProfile.id) { _, _ in
            Task { await refreshDiagnosticsData() }
        }
        .sheet(item: $pendingToLink) { pending in
            ManualLinkPickerSheet(pending: pending) { booked in
                linkTransactions(pending: pending, booked: booked)
            }
        }
        .sheet(isPresented: $showAllPendingTransitions) {
            NavigationStack {
                List {
                    if allPendingTransitionsLoading {
                        HStack(spacing: 10) {
                            ProgressView().tint(AppDesign.accent)
                            Text("Chargement des transitions…")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                        .padding(.vertical, 4)
                    } else if allPendingTransitionItems.isEmpty {
                        Text("Aucune transaction en attente.")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    } else {
                        ForEach(allPendingTransitionItems, id: \.pending.id) { item in
                            pendingTransitionRow(item)
                        }
                    }
                }
                .appListStyle()
                .scrollContentBackground(.hidden)
                .background(AppDesign.background)
                .navigationTitle("Toutes les transitions")
                .appPageHeader()
                .toolbar {
                    AppToolbarItem(placement: .topBarTrailing) {
                        Button("Fermer") { showAllPendingTransitions = false }
                    }
                }
            }
            .tint(AppDesign.accent)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $categoryPickerTx) { tx in
            CategoryPickerSheet(transaction: tx, categories: categories) { newCategory in
                tx.category = newCategory
                modelContext.safeSave()
                selectedTx = tx
                Task { await loadExplanation(for: tx) }
            }
        }
    }

    // MARK: - Section : Score de santé

    private var healthScoreSection: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: healthScore.icon)
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(healthScore.color)
                    .frame(width: 36)

                VStack(alignment: .leading, spacing: 3) {
                    Group {
                        switch healthScore {
                        case .good:    Text("Tout est en ordre")
                        case .warning: Text("Points d'attention")
                        case .issue:   Text("Action requise")
                        case .loading: Text("Analyse…")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppDesign.titleColor)

                    Text(healthScore.label)
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                        .lineLimit(2)
                }
            }
            .padding(.vertical, 4)
        }
        .listRowBackground(
            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                .fill(healthScore.color.opacity(0.08))
                .padding(.horizontal, 4)
        )
    }

    // MARK: - Section : Synchronisation

    private var syncStatusSection: some View {
        Section {
            let lastRefresh = UserDefaults.standard.object(
                forKey: ProfileStore.defaultsKey("lastRefreshDate", profileId: profileId)
            ) as? Date
            let ebConnected = KeychainHelper.loadEBSessionId(profileId: profileId.uuidString) != nil
            let morningEnabled = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyMorning)
            let eveningEnabled = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyEvening)
            let morningHour = NotificationScheduler.configuredMorningHour()
            let eveningHour = NotificationScheduler.configuredEveningHour()

            HStack(spacing: 12) {
                settingIcon("arrow.clockwise", color: AppDesign.settingsTeal)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dernière sync")
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppDesign.titleColor)
                    Text(lastRefresh.map { $0.shortTimeLabel } ?? "Jamais synchronisé")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }

            HStack(spacing: 12) {
                settingIcon("building.columns.fill", color: AppDesign.settingsBlue)
                Text("Enable Banking")
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AppDesign.titleColor)
                Spacer()
                connectionBadge(connected: ebConnected, healthy: ebConnected)
            }

            HStack(spacing: 12) {
                settingIcon("clock.fill", color: AppDesign.settingsGold)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fenêtres de sync auto")
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppDesign.titleColor)
                    Group {
                        if morningEnabled || eveningEnabled {
                            Text([
                                morningEnabled ? "Matin \(morningHour)h" : nil,
                                eveningEnabled ? "Soir \(eveningHour)h" : nil
                            ].compactMap { $0 }.joined(separator: " · "))
                        } else {
                            Text("Désactivées")
                        }
                    }
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
                }
            }

            // Force sync
            Button {
                Task { await forceSyncNow() }
            } label: {
                HStack(spacing: 12) {
                    settingIcon("bolt.fill", color: AppDesign.accentFill)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isSyncing ? "Synchronisation en cours…" : "Forcer la synchronisation")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(isSyncing ? AppDesign.captionColor : AppDesign.accent)
                        if let msg = syncFeedback {
                            Text(msg)
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                    Spacer()
                    if isSyncing {
                        ProgressView().tint(AppDesign.accent).scaleEffect(0.8)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(isSyncing)

            // Reset date de dernière sync
            Button(role: .destructive) {
                UserDefaults.standard.removeObject(
                    forKey: ProfileStore.defaultsKey("lastRefreshDate", profileId: profileId)
                )
                syncFeedback = "Date réinitialisée — prochain sync sera complet"
            } label: {
                HStack(spacing: 12) {
                    settingIcon("clock.arrow.trianglehead.counterclockwise.rotate.90", color: AppDesign.orange)
                    Text("Réinitialiser la date de sync")
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppDesign.orange)
                }
            }
            .buttonStyle(.plain)

        } header: {
            settingsSectionHeader("Synchronisation")
        }
        .appRowBackground()
    }

    // MARK: - Section : Historique des syncs (feature 2)

    private var syncHistorySection: some View {
        Section {
            if syncHistory.isEmpty {
                Text("Aucun historique disponible. L'historique se construit au fil des prochains syncs.")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
                    .padding(.vertical, 2)
            } else {
                ForEach(syncHistory) { entry in
                    HStack(spacing: 12) {
                        Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(entry.succeeded ? AppDesign.emerald : AppDesign.rose)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(entry.date.shortTimeLabel)
                                    .font(AppTypography.rowTitle)
                                    .foregroundStyle(AppDesign.titleColor)
                                Text(entry.trigger == "pull" ? "Manuel" : (entry.trigger == "background" ? "Arrière-plan" : "Auto"))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(entry.trigger == "pull" ? AppDesign.accent : AppDesign.captionColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(
                                        (entry.trigger == "pull" ? AppDesign.accent : AppDesign.captionColor).opacity(0.12),
                                        in: Capsule()
                                    )
                            }
                            Text(entry.succeeded
                                 ? "\(entry.imported) tx importée\(entry.imported > 1 ? "s" : "") · \(String(format: "%.1f", entry.durationSeconds))s"
                                 : "Échec · \(String(format: "%.1f", entry.durationSeconds))s")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            settingsSectionHeader("Historique des syncs")
        }
        .appRowBackground()
    }

    private var pendingTransitionsSection: some View {
        Section {
            if reconciliationIsLoading {
                HStack(spacing: 10) {
                    ProgressView().tint(AppDesign.accent)
                    Text("Analyse des transactions en attente…")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .padding(.vertical, 4)
            } else if let r = reconciliation {
                HStack(spacing: 8) {
                    Image(systemName: "clock.badge.questionmark")
                        .font(.system(size: 13))
                        .foregroundStyle(AppDesign.captionColor)
                    Text("\(r.pendingCount) non liées (\(r.totalPendingCount) total)")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                    Spacer()
                    if r.matchedCount > 0 {
                        Label("\(r.matchedCount) matchés auto", systemImage: "checkmark.circle.fill")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.emerald)
                    }
                }

                if r.sample.isEmpty {
                    Text("Aucune transaction en attente.")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                        .padding(.vertical, 2)
                } else {
                    ForEach(r.sample, id: \.pending.id) { item in
                        pendingTransitionRow(item)
                    }
                    Button {
                        Task { await loadAllPendingTransitions() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "list.bullet.rectangle.portrait")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Voir toutes les non liées (\(r.pendingCount))")
                                .font(AppTypography.rowSubtitle.weight(.semibold))
                        }
                        .foregroundStyle(AppDesign.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            } else {
                Text("Chargement…")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
            }
        } header: {
            settingsSectionHeader("Transitions PDNG → BOOK")
        }
        .appRowBackground()
    }

    @ViewBuilder
    private func pendingTransitionRow(_ item: PendingToBookMatchItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(item.pendingStatusLabel)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(AppDesign.orange.opacity(0.9), in: Capsule())

                Text(item.pendingTitle)
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(1)

                Spacer()

                Text(item.pendingAmountLabel)
                    .font(AppTypography.rowSubtitle.monospacedDigit())
                    .foregroundStyle(AppDesign.captionColor)
            }

            if let booked = item.booked {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(AppDesign.emerald)
                    Text("Lié auto · BOOK · \(booked.dateLabel) · \(booked.title)")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                        .lineLimit(1)
                }
            } else if isManuallyLinked(pending: item.pending) {
                HStack(spacing: 6) {
                    Image(systemName: "link.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(AppDesign.accent)
                    Text("Lien manuel enregistré")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.accent)
                }
            } else {
                Button {
                    pendingToLink = item.pending
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "link.badge.plus")
                            .font(.system(size: 12))
                        Text("Lier à un BOOK")
                            .font(AppTypography.rowSubtitle)
                    }
                    .foregroundStyle(AppDesign.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private func isManuallyLinked(pending: Transaction) -> Bool {
        let key = DashboardViewModel.normalizedLabelKey(for: pending.listDisplayTitle)
        return customEquivalences.contains { $0.pendingNormalizedKey == key }
    }

    // MARK: - Section : Liens manuels

    private var manualLinksSection: some View {
        Section {
            ForEach(customEquivalences) { rule in
                HStack(spacing: 12) {
                    Image(systemName: "link")
                        .font(.system(size: 13))
                        .foregroundStyle(AppDesign.captionColor)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(rule.pendingDisplayTitle)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10))
                                .foregroundStyle(AppDesign.captionColor)
                            Text(rule.bookedDisplayTitle)
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.vertical, 2)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        CustomEquivalenceStore.remove(id: rule.id, profileId: profileId)
                        customEquivalences = CustomEquivalenceStore.load(profileId: profileId)
                    } label: {
                        Label("Supprimer", systemImage: "trash")
                    }
                }
            }
        } header: {
            settingsSectionHeader("Liens manuels (\(customEquivalences.count))")
        }
        .appRowBackground()
    }

    // MARK: - Section : Doublons (feature 3)

    private var duplicatesSection: some View {
        Section {
            if isDuplicatesLoading {
                HStack(spacing: 10) {
                    ProgressView().tint(AppDesign.accent)
                    Text("Recherche de doublons…")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .padding(.vertical, 4)
            } else if detectedDuplicates.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(AppDesign.emerald)
                    Text("Aucun doublon détecté")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
            } else {
                ForEach(detectedDuplicates) { pair in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(AppDesign.orange)
                            Text(pair.tx1.displayTitle)
                                .font(AppTypography.rowTitle)
                                .foregroundStyle(AppDesign.titleColor)
                                .lineLimit(1)
                            Spacer()
                            Text(pair.tx1.amount.currencyFormatted)
                                .font(AppTypography.rowSubtitle.monospacedDigit())
                                .foregroundStyle(AppDesign.captionColor)
                        }
                        // Boutons garder/supprimer pour chaque doublon
                        HStack(spacing: 8) {
                            duplicateKeptButton(keep: pair.tx1, delete: pair.tx2)
                            Divider().frame(height: 28)
                            duplicateKeptButton(keep: pair.tx2, delete: pair.tx1)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        } header: {
            HStack {
                settingsSectionHeader("Doublons potentiels")
                Spacer()
                if !detectedDuplicates.isEmpty {
                    Text("\(detectedDuplicates.count)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppDesign.orange, in: Capsule())
                }
            }
        }
        .appRowBackground()
    }

    // MARK: - Section : Transactions orphelines (feature 7)

    private var orphansSection: some View {
        Section {
            if isOrphansLoading {
                HStack(spacing: 10) {
                    ProgressView().tint(AppDesign.accent)
                    Text("Recherche…")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .padding(.vertical, 4)
            } else if orphanTransactions.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(AppDesign.emerald)
                    Text("Aucune transaction orpheline")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
            } else {
                ForEach(orphanTransactions.prefix(10)) { tx in
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(AppDesign.rose)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tx.displayTitle)
                                .font(AppTypography.rowTitle)
                                .foregroundStyle(AppDesign.titleColor)
                                .lineLimit(1)
                            Text(tx.date.shortTimeLabel)
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                        Spacer()
                        Text(tx.amount.currencyFormatted)
                            .font(AppTypography.rowSubtitle.monospacedDigit())
                            .foregroundStyle(AppDesign.captionColor)
                    }
                    .padding(.vertical, 2)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            modelContext.delete(tx)
                            modelContext.safeSave()
                            orphanTransactions.removeAll { $0.id == tx.id }
                            computeHealthScore()
                        } label: {
                            Label("Supprimer", systemImage: "trash")
                        }
                        Button {
                            tx.isHidden = true
                            modelContext.safeSave()
                            orphanTransactions.removeAll { $0.id == tx.id }
                            computeHealthScore()
                        } label: {
                            Label("Masquer", systemImage: "eye.slash")
                        }
                        .tint(AppDesign.orange)
                    }
                }
                if orphanTransactions.count > 10 {
                    Text("+ \(orphanTransactions.count - 10) autres")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }
        } header: {
            HStack {
                settingsSectionHeader("Transactions orphelines")
                Spacer()
                if !orphanTransactions.isEmpty {
                    Text("\(orphanTransactions.count)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppDesign.rose, in: Capsule())
                }
            }
        }
        .appRowBackground()
    }

    // MARK: - Section : Règles de catégorisation (feature 6)

    private var autoRulesSection: some View {
        Section {
            if autoRules.isEmpty {
                Text("Aucune règle de catégorisation configurée.")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
            } else {
                ForEach(autoRules.prefix(20)) { rule in
                    HStack(spacing: 12) {
                        Image(systemName: rule.isActive ? "tag.fill" : "tag")
                            .font(.system(size: 13))
                            .foregroundStyle(rule.isActive ? AppDesign.accent : AppDesign.captionColor)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.keyword)
                                .font(AppTypography.rowTitle)
                                .foregroundStyle(rule.isActive ? AppDesign.titleColor : AppDesign.captionColor)
                                .lineLimit(1)
                            if let cat = categories.first(where: { $0.id == rule.categoryId }) {
                                Text("→ \(cat.name)")
                                    .font(AppTypography.rowSubtitle)
                                    .foregroundStyle(AppDesign.captionColor)
                            }
                        }

                        Spacer()

                        if !rule.isActive {
                            Text("Inactif")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AppDesign.captionColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppDesign.captionColor.opacity(0.12), in: Capsule())
                        }
                    }
                    .padding(.vertical, 2)
                }
                if autoRules.count > 20 {
                    Text("+ \(autoRules.count - 20) autres règles")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }
        } header: {
            HStack {
                settingsSectionHeader("Règles de catégorisation")
                Spacer()
                Text("\(autoRules.filter { $0.isActive }.count) actives")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AppDesign.captionColor)
            }
        }
        .appRowBackground()
    }

    // MARK: - Section : Explorer

    private var exploreSection: some View {
        Section {
            Picker("Statut", selection: $statusFilter) {
                ForEach(DiagnosticsBankStatusFilter.allCases) { st in
                    Text(st.rawValue).tag(st)
                }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(.init(top: 8, leading: 0, bottom: 8, trailing: 0))
            .onChange(of: statusFilter) { _, _ in Task { await reloadResults() } }

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(AppDesign.captionColor)
                    .font(.system(size: 14))
                TextField("Rechercher un libellé…", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .onSubmit { Task { await reloadResults() } }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        Task { await reloadResults() }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(AppDesign.captionColor)
                    }
                    .buttonStyle(.plain)
                }
            }
            .appRowBackground()

            if isLoadingResults {
                HStack(spacing: 10) {
                    ProgressView().tint(AppDesign.accent)
                    Text("Chargement…")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .appRowBackground()
            } else if results.isEmpty {
                Text("Aucun résultat pour ces filtres.")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
                    .appRowBackground()
            } else {
                ForEach(results.prefix(30)) { tx in
                    Button {
                        selectedTx = tx
                        explanation = nil
                        Task { await loadExplanation(for: tx) }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(tx.displayTitle)
                                    .font(AppTypography.rowTitle)
                                    .foregroundStyle(AppDesign.titleColor)
                                    .lineLimit(1)
                                Text(tx.date.shortTimeLabel)
                                    .font(AppTypography.rowSubtitle)
                                    .foregroundStyle(AppDesign.captionColor)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 3) {
                                let st = (tx.bankTransactionStatus ?? "").uppercased()
                                if !st.isEmpty {
                                    Text(st)
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(st == "BOOK" ? AppDesign.emerald : AppDesign.orange)
                                }
                                Text(tx.amount.currencyFormatted)
                                    .font(AppTypography.rowSubtitle.monospacedDigit())
                                    .foregroundStyle(AppDesign.captionColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(
                        selectedTx?.id == tx.id ? AppDesign.accent.opacity(0.08) : AppDesign.cardBackground
                    )
                }
            }
        } header: {
            HStack {
                settingsSectionHeader("Explorer les transactions")
                Spacer()
                Button { Task { await reloadResults() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppDesign.accent)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Section : Catégorisation

    private var categorizationSection: some View {
        Section {
            if let tx = selectedTx {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tx.displayTitle)
                                .font(AppTypography.rowTitle)
                                .foregroundStyle(AppDesign.titleColor)
                            let st = (tx.bankTransactionStatus ?? "").uppercased()
                            Text([st.isEmpty ? nil : st, tx.category?.name]
                                .compactMap { $0 }.joined(separator: " · "))
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                        }
                        Spacer()
                        Text(tx.amount.currencyFormatted)
                            .font(AppTypography.rowTitle.monospacedDigit())
                            .foregroundStyle(AppDesign.titleColor)
                    }

                    if explanationIsLoading {
                        HStack(spacing: 8) {
                            ProgressView().tint(AppDesign.accent)
                            Text("Analyse…")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    } else if let exp = explanation {
                        Divider()
                        explanationBody(exp)
                    }

                    // Correction manuelle de catégorie
                    Divider()
                    Button {
                        categoryPickerTx = tx
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "pencil.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(AppDesign.accent)
                            Text("Corriger la catégorie")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.accent)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
                .padding(.vertical, 4)
            }
        } header: {
            HStack {
                settingsSectionHeader("Catégorisation expliquée")
                Spacer()
                if selectedTx != nil {
                    Button {
                        selectedTx = nil
                        explanation = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                    .buttonStyle(.plain)
                    .opacity(selectedTx != nil ? 1 : 0)
                }
            }
        }
        .appRowBackground()
    }

    @ViewBuilder
    private func explanationBody(_ exp: CategorySuggestionExplanation) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            diagRow("Auto-apply",        value: exp.applicable ? "Oui" : "Non",       ok: exp.applicable)
            diagRow("Raison",            value: exp.preferHistoryCategoryReason)
            diagRow("Clé normalisée",    value: exp.needleKey.isEmpty ? "—" : exp.needleKey)
            diagRow("Match strict",      value: exp.strictMatched ? "✓" : "✗",        ok: exp.strictMatched)
            diagRow("Match clé",         value: exp.keyMatched ? "✓" : "✗",           ok: exp.keyMatched)
            if let score = exp.bestFuzzyScore {
                let ok = exp.acceptedByFuzzyThreshold ?? false
                diagRow("Fuzzy", value: "\(String(format: "%.2f", score)) \(ok ? "✓" : "✗")", ok: ok)
            } else {
                diagRow("Fuzzy", value: "—")
            }
            diagRow("Catégorie suggérée", value: exp.suggestedCategoryName)
            diagRow("Historique",         value: "\(exp.historySampleCount) tx")
        }
    }

    @ViewBuilder
    private func diagRow(_ label: String, value: String, ok: Bool? = nil) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(AppTypography.rowSubtitle)
                .foregroundStyle(AppDesign.captionColor)
                .frame(minWidth: 110, alignment: .leading)
            Text(value)
                .font(AppTypography.rowSubtitle)
                .foregroundStyle(
                    ok == nil ? AppDesign.titleColor
                    : (ok! ? AppDesign.emerald : AppDesign.rose)
                )
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    // MARK: - Vue helper : bouton doublon

    @ViewBuilder
    private func duplicateKeptButton(keep: Transaction, delete: Transaction) -> some View {
        Button {
            deleteDuplicate(delete)
        } label: {
            VStack(spacing: 2) {
                Text("Garder")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppDesign.emerald)
                Text(keep.date.shortTimeLabel)
                    .font(.caption2)
                    .foregroundStyle(AppDesign.captionColor)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(AppDesign.emerald.opacity(0.08), in: RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Action : Supprimer doublon

    private func deleteDuplicate(_ tx: Transaction) {
        modelContext.delete(tx)
        modelContext.safeSave()
        Task {
            await loadDuplicates()
            computeHealthScore()
        }
    }

    // MARK: - Action : Force sync

    private func forceSyncNow() async {
        guard !isSyncing else { return }
        isSyncing = true
        syncFeedback = nil
        defer { isSyncing = false }

        let hasEB = KeychainHelper.loadEBSessionId(profileId: profileId.uuidString) != nil
        if hasEB {
            let result = await EnableBankingService.refreshAndImportTransactions(
                modelContext: modelContext,
                profileId: profileId.uuidString
            )
            let count = result.imported.count
            UserDefaults.standard.set(Date(), forKey: ProfileStore.defaultsKey("lastRefreshDate", profileId: profileId))
            syncFeedback = count > 0 ? "\(count) transaction\(count > 1 ? "s" : "") importée\(count > 1 ? "s" : "")" : "Aucune nouvelle transaction"
            SyncHistoryStore.append(
                SyncHistoryEntry(date: Date(), imported: count, durationSeconds: 0,
                                 succeeded: true, trigger: "diag"),
                profileId: profileId
            )
            syncHistory = SyncHistoryStore.load(profileId: profileId)
        } else {
            syncFeedback = "Enable Banking non connecté"
        }
        computeHealthScore()
    }

    // MARK: - Action : Lier manuellement

    private func linkTransactions(pending: Transaction, booked: Transaction) {
        let pendingKey = DashboardViewModel.normalizedLabelKey(for: pending.listDisplayTitle)
        let bookedKey = DashboardViewModel.normalizedLabelKey(for: booked.listDisplayTitle)

        let rule = CustomLabelEquivalence(
            pendingNormalizedKey: pendingKey,
            bookedNormalizedKey: bookedKey,
            createdAt: Date(),
            pendingDisplayTitle: pending.displayTitle,
            bookedDisplayTitle: booked.displayTitle
        )
        CustomEquivalenceStore.add(rule, profileId: profileId)
        customEquivalences = CustomEquivalenceStore.load(profileId: profileId)

        pending.isHidden = true
        modelContext.safeSave()

        reconciliation = nil
        Task {
            await loadReconciliation()
            computeHealthScore()
        }
    }

    // MARK: - Chargement données

    @MainActor
    private func refreshDiagnosticsData() async {
        customEquivalences = CustomEquivalenceStore.load(profileId: profileId)
        syncHistory = SyncHistoryStore.load(profileId: profileId)
        await loadReconciliation()
        await reloadResults()
        await loadDuplicates()
        await loadOrphans()
        computeHealthScore()
    }

    private func loadReconciliation() async {
        guard !reconciliationIsLoading else { return }
        reconciliationIsLoading = true
        defer { reconciliationIsLoading = false }
        reconciliation = computePendingToBookMatches(limitPending: 120, limitBooked: 800, sampleLimit: 8)
    }

    private func loadAllPendingTransitions() async {
        guard !allPendingTransitionsLoading else { return }
        allPendingTransitionsLoading = true
        defer { allPendingTransitionsLoading = false }
        let full = computePendingToBookMatches(limitPending: 1500, limitBooked: 2500, sampleLimit: 1500)
        allPendingTransitionItems = full.sample
        showAllPendingTransitions = true
    }

    private func reloadResults() async {
        isLoadingResults = true
        defer { isLoadingResults = false }
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1200
        let all = (try? modelContext.fetch(descriptor)) ?? []
        let filtered = all.filter { tx in
            guard !tx.isHidden else { return false }
            if statusFilter != .all {
                let st = (tx.bankTransactionStatus ?? "").uppercased()
                switch statusFilter {
                case .book:        if st != "BOOK" { return false }
                case .pending:     if !(st == "PDNG" || st == "OTHR") { return false }
                case .pendingPdng: if st != "PDNG" { return false }
                case .pendingOthr: if st != "OTHR" { return false }
                case .all: break
                }
            }
            if let cid = selectedCategoryId, tx.category?.id != cid { return false }
            if !trimmed.isEmpty {
                let t1 = tx.displayTitle.lowercased()
                let t2 = tx.listDisplayTitle.lowercased()
                if !(t1.contains(trimmed) || t2.contains(trimmed)) { return false }
            }
            return true
        }
        self.results = Array(filtered.prefix(200))
    }

    private func loadExplanation(for tx: Transaction) async {
        explanationIsLoading = true
        explanation = nil
        defer { explanationIsLoading = false }
        guard tx.type == .expense else {
            explanation = CategorySuggestionExplanation(
                applicable: false,
                preferHistoryCategoryReason: "Catégorisation auto uniquement pour les dépenses.",
                needleKey: "", strictMatched: false, keyMatched: false,
                bestFuzzyScore: nil, acceptedByFuzzyThreshold: nil,
                suggestedCategoryName: "—", historySampleCount: 0
            )
            return
        }
        explanation = suggestCategoryWithExplanation(tx: tx, context: modelContext)
    }

    private func loadDuplicates() async {
        isDuplicatesLoading = true
        defer { isDuplicatesLoading = false }
        detectedDuplicates = computeDuplicates()
    }

    private func loadOrphans() async {
        isOrphansLoading = true
        defer { isOrphansLoading = false }
        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1000
        let all = (try? modelContext.fetch(descriptor)) ?? []
        orphanTransactions = all.filter {
            !$0.isHidden && $0.account == nil && $0.creditedToManualAccountId == nil
        }
    }


    // MARK: - Score de santé

    private func computeHealthScore() {
        let ebConnected = KeychainHelper.loadEBSessionId(profileId: profileId.uuidString) != nil
        let lastRefresh = UserDefaults.standard.object(
            forKey: ProfileStore.defaultsKey("lastRefreshDate", profileId: profileId)
        ) as? Date
        let syncAge = lastRefresh.map { -$0.timeIntervalSinceNow } ?? Double.infinity

        let unmatchedPdng = reconciliation?.sample.filter {
            $0.booked == nil && !isManuallyLinked(pending: $0.pending)
        }.count ?? 0

        let dupCount = detectedDuplicates.count
        let orphanCount = orphanTransactions.count

        if !ebConnected {
            healthScore = .issue("Enable Banking déconnecté")
        } else if syncAge > 86400 {
            healthScore = .issue("Sync > 24h · vérifie la connexion")
        } else if syncAge > 7200 || unmatchedPdng > 3 || dupCount > 0 || orphanCount > 0 {
            var parts: [String] = []
            if unmatchedPdng > 0 { parts.append("\(unmatchedPdng) PDNG sans match") }
            if dupCount > 0 { parts.append("\(dupCount) doublon\(dupCount > 1 ? "s" : "")") }
            if orphanCount > 0 { parts.append("\(orphanCount) orpheline\(orphanCount > 1 ? "s" : "")") }
            if syncAge > 7200 { parts.append("sync > 2h") }
            healthScore = .warning(parts.isEmpty ? "Attention" : parts.joined(separator: " · "))
        } else {
            healthScore = .good("Sync récente · aucun doublon · aucune anomalie")
        }
    }

    // MARK: - Logique reconciliation PDNG → BOOK

    private func computePendingToBookMatches(limitPending: Int, limitBooked: Int, sampleLimit: Int) -> PendingToBookReconciliation {
        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = max(2000, limitPending * 20)
        let allRecent = (try? modelContext.fetch(descriptor)) ?? []

        let pendings = Array(
            allRecent.filter { t in
                guard !t.isHidden, t.account != nil else { return false }
                let st = (t.bankTransactionStatus ?? "").uppercased()
                return st == "PDNG" || st == "OTHR"
            }.prefix(limitPending)
        )

        guard !pendings.isEmpty else {
            return PendingToBookReconciliation(pendingCount: 0, totalPendingCount: 0, matchedCount: 0, sample: [])
        }

        let cal = Calendar.current
        let minDate = pendings.map(\.date).min() ?? Date()
        let maxDate = pendings.map(\.date).max() ?? Date()
        let rangeStart = cal.date(byAdding: .day, value: -3, to: minDate) ?? minDate
        let rangeEnd = cal.date(byAdding: .day, value: 4, to: maxDate) ?? maxDate

        let booked = Array(
            allRecent.filter { t in
                guard !t.isHidden, t.account != nil else { return false }
                let st = (t.bankTransactionStatus ?? "").uppercased()
                guard st != "PDNG" && st != "OTHR" else { return false }
                return t.date >= rangeStart && t.date <= rangeEnd
            }.prefix(limitBooked)
        )

        var matchedCount = 0
        var sample: [PendingToBookMatchItem] = []
        var unmatchedSample: [PendingToBookMatchItem] = []

        for pending in pendings {
            let mc = pending.merchant.isEmpty ? EBTransaction.merchantPart(from: pending.note) : pending.merchant
            let pendingTokens = merchantCoreTokensForMerge(mc)
            let status = (pending.bankTransactionStatus ?? "").uppercased()
            let amount = pending.amount
            let pendingDay = cal.startOfDay(for: pending.date)

            let best = booked
                .filter { cand in
                    cand.type == pending.type
                    && (cand.bankTransactionStatus ?? "").uppercased() != "PDNG"
                    && (cand.bankTransactionStatus ?? "").uppercased() != "OTHR"
                    && abs(cand.amount - amount) <= 0.02
                }
                .compactMap { cand -> (delta: TimeInterval, cand: Transaction)? in
                    let cm = cand.merchant.isEmpty ? EBTransaction.merchantPart(from: cand.note) : cand.merchant
                    let candTokens = merchantCoreTokensForMerge(cm)
                    let sim = jaccard(pendingTokens, candTokens)
                    let candDay = cal.startOfDay(for: cand.date)
                    let dayDelta = abs(cal.dateComponents([.day], from: pendingDay, to: candDay).day ?? 0)
                    guard dayDelta <= 3 else { return nil }
                    let hasStrongToken = hasStrongCommonMerchantToken(pendingTokens, candTokens)
                    let relaxed = dayDelta <= 2 && sim >= 0.30
                    guard sim >= 0.45 || relaxed || hasStrongToken else { return nil }
                    return (abs(cand.date.timeIntervalSince(pending.date)), cand)
                }
                .sorted { $0.delta < $1.delta }
                .first

            let bookedMatch = best.map {
                BookedMatch(tx: $0.cand, dateLabel: $0.cand.date.shortTimeLabel, title: $0.cand.displayTitle)
            }
            if bookedMatch != nil { matchedCount += 1 }

            let item = PendingToBookMatchItem(
                pending: pending,
                pendingTitle: pending.displayTitle,
                pendingAmountLabel: pending.amount.currencyFormatted,
                pendingStatusLabel: status.isEmpty ? "—" : status,
                booked: bookedMatch
            )
            sample.append(item)
            if bookedMatch == nil && !isManuallyLinked(pending: pending) {
                unmatchedSample.append(item)
            }
            if sample.count >= sampleLimit { break }
        }

        return PendingToBookReconciliation(
            pendingCount: unmatchedSample.count,
            totalPendingCount: pendings.count,
            matchedCount: matchedCount,
            sample: unmatchedSample
        )
    }

    // MARK: - Logique doublons

    private func computeDuplicates() -> [DuplicatePair] {
        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 500
        let all = (try? modelContext.fetch(descriptor)) ?? []
        let books = all.filter {
            !$0.isHidden && ($0.bankTransactionStatus ?? "").uppercased() == "BOOK"
        }

        var pairs: [DuplicatePair] = []
        for i in 0..<books.count {
            for j in (i + 1)..<books.count {
                let a = books[i], b = books[j]
                guard String(format: "%.2f", a.amount) == String(format: "%.2f", b.amount) else { continue }
                guard a.type == b.type else { continue }
                guard abs(a.date.timeIntervalSince(b.date)) <= 3 * 86400 else { continue }
                let keyA = normalizedAutoCategoryKey([a.merchant, a.note].joined(separator: " "))
                let keyB = normalizedAutoCategoryKey([b.merchant, b.note].joined(separator: " "))
                guard !keyA.isEmpty, !keyB.isEmpty else { continue }
                if keyA == keyB || jaccard(tokenSetAutoCategory(keyA), tokenSetAutoCategory(keyB)) >= 0.7 {
                    pairs.append(DuplicatePair(tx1: a, tx2: b))
                    if pairs.count >= 10 { return pairs }
                }
            }
        }
        return pairs
    }

    // MARK: - Logique catégorisation expliquée

    private func suggestCategoryWithExplanation(tx: Transaction, context: ModelContext) -> CategorySuggestionExplanation {
        let shouldPreferHistory = tx.isPendingBankBooking || tx.category == nil || tx.category?.name == "Autres"
        let reason: String = {
            if tx.isPendingBankBooking { return "Transaction PDNG/OTHR → privilégier l'historique." }
            if tx.category == nil { return "Catégorie absente → privilégier l'historique." }
            return "Catégorie « Autres » → privilégier l'historique."
        }()

        let needleKey = normalizedAutoCategoryKey([tx.merchant, tx.note].joined(separator: " "))
        let needleTokens = tokenSetAutoCategory(needleKey)
        let target = Double(String(format: "%.2f", tx.amount)) ?? tx.amount

        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 2000
        let fetched = (try? context.fetch(descriptor)) ?? []
        let history = fetched.filter {
            !$0.isHidden && $0.type == .expense && $0.category != nil
            && ($0.bankTransactionStatus ?? "").uppercased() != "PDNG"
            && ($0.bankTransactionStatus ?? "").uppercased() != "OTHR"
        }

        guard shouldPreferHistory, !needleKey.isEmpty else {
            return CategorySuggestionExplanation(
                applicable: shouldPreferHistory, preferHistoryCategoryReason: reason,
                needleKey: needleKey, strictMatched: false, keyMatched: false,
                bestFuzzyScore: nil, acceptedByFuzzyThreshold: nil,
                suggestedCategoryName: tx.category?.name ?? "—", historySampleCount: history.count
            )
        }

        for hist in history {
            let k = normalizedAutoCategoryKey([hist.merchant, hist.note].joined(separator: " "))
            if k == needleKey, (Double(String(format: "%.2f", hist.amount)) ?? hist.amount) == target {
                return CategorySuggestionExplanation(
                    applicable: true, preferHistoryCategoryReason: reason,
                    needleKey: needleKey, strictMatched: true, keyMatched: true,
                    bestFuzzyScore: nil, acceptedByFuzzyThreshold: nil,
                    suggestedCategoryName: hist.category?.name ?? "—", historySampleCount: history.count
                )
            }
        }
        for hist in history {
            let k = normalizedAutoCategoryKey([hist.merchant, hist.note].joined(separator: " "))
            if k == needleKey {
                return CategorySuggestionExplanation(
                    applicable: true, preferHistoryCategoryReason: reason,
                    needleKey: needleKey, strictMatched: false, keyMatched: true,
                    bestFuzzyScore: nil, acceptedByFuzzyThreshold: nil,
                    suggestedCategoryName: hist.category?.name ?? "—", historySampleCount: history.count
                )
            }
        }
        var bestScore: Double?
        var bestCategoryName = "—"
        for hist in history {
            let k = normalizedAutoCategoryKey([hist.merchant, hist.note].joined(separator: " "))
            guard !k.isEmpty else { continue }
            let score = jaccard(needleTokens, tokenSetAutoCategory(k))
            guard score > 0 else { continue }
            let bonus = (Double(String(format: "%.2f", hist.amount)) ?? hist.amount) == target ? 0.25 : 0.0
            let total = score + bonus
            if bestScore == nil || total > bestScore! {
                bestScore = total
                bestCategoryName = hist.category?.name ?? "—"
            }
        }
        let accepted = (bestScore ?? 0) >= 0.55
        return CategorySuggestionExplanation(
            applicable: true, preferHistoryCategoryReason: reason,
            needleKey: needleKey, strictMatched: false, keyMatched: false,
            bestFuzzyScore: bestScore, acceptedByFuzzyThreshold: accepted,
            suggestedCategoryName: accepted ? bestCategoryName : "—",
            historySampleCount: history.count
        )
    }

    // MARK: - Normalisations partagées

    private func merchantCoreTokensForMerge(_ s: String) -> Set<String> {
        let cleaned = s
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: "\\", with: " ")
            .replacingOccurrences(of: "*", with: " ")
            .replacingOccurrences(of: "CB", with: " ", options: .caseInsensitive)
            .replacingOccurrences(of: "carte", with: " ", options: .caseInsensitive)
            .replacingOccurrences(of: "\\d+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "[^\\p{L}]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return tokenSet(cleaned)
    }

    private func tokenSet(_ s: String) -> Set<String> {
        Set(s.split(separator: " ").map(String.init).filter { $0.count >= 3 })
    }

    private func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let uni = a.union(b).count
        guard uni != 0 else { return 0 }
        return Double(a.intersection(b).count) / Double(uni)
    }

    private func hasStrongCommonMerchantToken(_ a: Set<String>, _ b: Set<String>) -> Bool {
        let stopwords: Set<String> = [
            "fr", "it", "de", "es", "nl", "be",
            "paris", "roma", "orly", "aeroport", "aerogare", "pending",
            "carte", "paiement", "transaction"
        ]
        return !a.intersection(b).filter { token in
            token.count >= 5 && !stopwords.contains(token)
        }.isEmpty
    }

    private func normalizedAutoCategoryKey(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: "\\d+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[^\\p{L}]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func tokenSetAutoCategory(_ s: String) -> Set<String> {
        Set(s.split(separator: " ").map { $0.lowercased() }.filter { $0.count >= 3 })
    }
}

// MARK: - Sheet : Choisir la transaction BOOK

struct ManualLinkPickerSheet: View {
    let pending: Transaction
    var onLink: (Transaction) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var candidates: [Transaction] = []

    private var filtered: [Transaction] {
        guard !searchText.isEmpty else { return candidates }
        let t = searchText.lowercased()
        return candidates.filter {
            $0.displayTitle.lowercased().contains(t) || $0.listDisplayTitle.lowercased().contains(t)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Sélectionne la transaction BOOK correspondante à « \(pending.displayTitle) » (\(pending.amount.currencyFormatted)).")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .listRowBackground(Color.clear)

                Section {
                    if filtered.isEmpty {
                        Text(candidates.isEmpty ? "Aucune transaction BOOK trouvée." : "Aucun résultat.")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    } else {
                        ForEach(filtered) { tx in
                            Button {
                                onLink(tx)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(tx.displayTitle)
                                            .font(AppTypography.rowTitle)
                                            .foregroundStyle(AppDesign.titleColor)
                                            .lineLimit(1)
                                        Text(tx.date.shortTimeLabel)
                                            .font(AppTypography.rowSubtitle)
                                            .foregroundStyle(AppDesign.captionColor)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 3) {
                                        if abs(tx.amount - pending.amount) < 0.01 {
                                            Text("Même montant")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(AppDesign.emerald)
                                        }
                                        Text(tx.amount.currencyFormatted)
                                            .font(AppTypography.rowSubtitle.monospacedDigit())
                                            .foregroundStyle(AppDesign.captionColor)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    settingsSectionHeader("Transactions BOOK récentes")
                }
                .appRowBackground()
            }
            .appListStyle()
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .searchable(text: $searchText, prompt: "Rechercher…")
            .navigationTitle("Lier à un BOOK")
            .appPageHeader()
            .tint(AppDesign.accent)
            .toolbar {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                        .foregroundStyle(CurveDesign.barAccent)
                }
            }
        }
        .onAppear { loadCandidates() }
    }

    private func loadCandidates() {
        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 500
        let all = (try? modelContext.fetch(descriptor)) ?? []
        candidates = all
            .filter { tx in
                guard !tx.isHidden else { return false }
                let st = (tx.bankTransactionStatus ?? "").uppercased()
                guard st != "PDNG" && st != "OTHR" else { return false }
                return tx.type == pending.type
            }
            .sorted { a, b in
                let aMatch = abs(a.amount - pending.amount) < 0.01
                let bMatch = abs(b.amount - pending.amount) < 0.01
                if aMatch != bMatch { return aMatch }
                return a.date > b.date
            }
    }
}

// MARK: - Sheet : Corriger la catégorie

struct CategoryPickerSheet: View {
    let transaction: Transaction
    let categories: [Category]
    var onSelect: (Category) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var filtered: [Category] {
        guard !searchText.isEmpty else { return categories }
        return categories.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Text(transaction.displayTitle)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                            .lineLimit(1)
                        Spacer()
                        Text(transaction.amount.currencyFormatted)
                            .font(AppTypography.rowSubtitle.monospacedDigit())
                            .foregroundStyle(AppDesign.captionColor)
                    }
                    if let current = transaction.category {
                        HStack(spacing: 6) {
                            Image(systemName: "tag.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(AppDesign.captionColor)
                            Text("Catégorie actuelle : \(current.name)")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                }
                .appRowBackground()

                Section {
                    ForEach(filtered) { cat in
                        Button {
                            onSelect(cat)
                            dismiss()
                        } label: {
                            HStack {
                                Text(cat.name)
                                    .font(AppTypography.rowTitle)
                                    .foregroundStyle(AppDesign.titleColor)
                                Spacer()
                                if transaction.category?.id == cat.id {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(AppDesign.accent)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    settingsSectionHeader("Choisir une catégorie")
                }
                .appRowBackground()
            }
            .appListStyle()
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .searchable(text: $searchText, prompt: "Rechercher une catégorie…")
            .navigationTitle("Corriger la catégorie")
            .appPageHeader()
            .tint(AppDesign.accent)
            .toolbar {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                        .foregroundStyle(CurveDesign.barAccent)
                }
            }
        }
    }
}
