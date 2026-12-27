import Darwin
import SwiftUI
import SwiftData

struct DebugSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager

    // Sync metrics
    @State private var lastFetchDuration: Double = UserDefaults.standard.double(forKey: "debugLastFetchDuration")
    @State private var lastFetchMode: String = UserDefaults.standard.string(forKey: "debugLastFetchMode") ?? "—"
    @State private var lastFetchAccountCount: Int = UserDefaults.standard.integer(forKey: "debugLastFetchAccountCount")
    @State private var lastFetchDate: Date? = UserDefaults.standard.object(forKey: "debugLastFetchDate") as? Date

    // DB stats
    @State private var transactionCount: Int = 0
    @State private var accountCount: Int = 0
    @State private var lastSyncDate: Date? = nil
    @State private var salaryDates: [Date] = []

    // Session tokens
    @State private var hasFinaryJWT = false
    @State private var finaryJWTExpiry: Date? = nil
    @State private var hasEBAppId = false
    @State private var hasEBPrivateKey = false
    @State private var hasEBSessionId = false

    // Sonde live de session EB (vrai statut côté Enable Banking)
    @State private var sessionProbe: EnableBankingService.SessionProbe? = nil
    @State private var isProbing = false
    #if DEBUG
    @State private var debugIssueIndex = 0  // test des bannières d'alerte sync
    #endif

    // Dashboard VM lifecycle
    @State private var vmInitialSyncDone = false
    @State private var vmHasAppeared = false
    @State private var vmDashboardVisible = false
    @State private var vmDisplayBalance: Double = 0
    @State private var vmAutoSyncRunning = false
    @State private var vmSceneRefreshRunning = false

    // Memory
    @State private var memoryMB: Double = 0
    @State private var memoryTimer: Timer? = nil

    // Confirmations destructives
    @State private var confirmClearFinary = false
    @State private var confirmClearEB = false
    @State private var confirmPurgeTx = false
    @State private var purgeResult: String? = nil

    // API Debug
    @State private var enableBankingAPIDebugReport: String = ""
    @State private var isEnableBankingAPIDebugLoading: Bool = false
    @State private var showEnableBankingAPIDebugSheet: Bool = false

    // Force resync historique (import déterministe, non annulable par le cycle de vie)
    @State private var isForceResyncing = false
    @State private var forceResyncResult: String? = nil

    // Accueil Debug
    @State private var upcomingEngineDebugText: String = ""
    @State private var showUpcomingDebugSheet: Bool = false

    var body: some View {
        List {
            syncPerformanceSection
            sessionSection
            dashboardLifecycleSection
            memorySection
            cacheResetSection
            enableBankingAPIDebugSection
            upcomingDebugSection
            databaseSection
            salaryPeriodsSection
        }
        .appListStyle()
        .scrollIndicators(.hidden)
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Debug")
        .appPageHeader()
        .onAppear {
            refreshAll()
            startMemoryTimer()
        }
        .onDisappear {
            memoryTimer?.invalidate()
            memoryTimer = nil
        }
        .sheet(isPresented: $showEnableBankingAPIDebugSheet) {
            NavigationStack {
                ScrollView {
                    Text(enableBankingAPIDebugReport.isEmpty ? "Aucun rapport g\u{00E9}n\u{00E9}r\u{00E9}." : enableBankingAPIDebugReport)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(AppDesign.captionColor)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                .background(AppDesign.background)
                .navigationTitle("Debug API Enable Banking")
                .appPageHeader()
                .toolbar {
                    AppToolbarItem(placement: .topBarLeading) {
                        Button("Fermer") { showEnableBankingAPIDebugSheet = false }
                    }
                }
            }
            .tint(AppDesign.accent)
            .presentationDetents([.large])
        }
        .sheet(isPresented: $showUpcomingDebugSheet) {
            NavigationStack {
                ScrollView {
                    Text(upcomingEngineDebugText.isEmpty ? "Aucun rapport g\u{00E9}n\u{00E9}r\u{00E9}." : upcomingEngineDebugText)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(AppDesign.captionColor)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                .background(AppDesign.background)
                .navigationTitle("Rapport Accueil complet")
                .appPageHeader()
                .toolbar {
                    AppToolbarItem(placement: .topBarLeading) {
                        Button("Fermer") { showUpcomingDebugSheet = false }
                    }
                }
            }
            .tint(AppDesign.accent)
            .presentationDetents([.large])
        }
    }

    // MARK: - Sections

    private var syncPerformanceSection: some View {
        Section {
            debugRow(label: "Dernier fetch", value: lastFetchDate.map { $0.formatted(date: .omitted, time: .shortened) } ?? "—")
            debugRow(label: "Mode fetch", value: lastFetchMode)
            debugRow(label: "Comptes fetchés", value: lastFetchAccountCount > 0 ? "\(lastFetchAccountCount)" : "—")
            debugRow(label: "Durée réseau", value: lastFetchDuration > 0 ? String(format: "%.2fs", lastFetchDuration) : "—")
        } header: { sectionHeader("Performances sync") }
        .appRowBackground()
    }

    private var sessionSection: some View {
        Section {
            if hasFinaryJWT {
                if let exp = finaryJWTExpiry {
                    let expired = exp < Date()
                    debugRow(
                        label: "JWT Finary",
                        value: (expired ? "EXPIRÉ " : "") + exp.formatted(date: .abbreviated, time: .shortened),
                        valueColor: expired ? .red : AppDesign.emerald
                    )
                } else {
                    debugRow(label: "JWT Finary", value: "Présent (exp. illisible)", valueColor: AppDesign.emerald)
                }
            } else {
                debugRow(label: "JWT Finary", value: "Absent", valueColor: .red)
            }
            debugRow(label: "EB App ID", value: hasEBAppId ? "Présent" : "Absent", valueColor: hasEBAppId ? AppDesign.emerald : .red)
            debugRow(label: "EB Clé privée", value: hasEBPrivateKey ? "Présente" : "Absente", valueColor: hasEBPrivateKey ? AppDesign.emerald : .red)
            debugRow(label: "EB Session ID", value: hasEBSessionId ? "Présent" : "Absent", valueColor: hasEBSessionId ? AppDesign.emerald : .orange)

            // Sonde live : appelle GET /sessions/{id} pour connaître le VRAI statut
            // (la simple présence du session_id ne garantit pas qu'il soit encore valide).
            if hasEBSessionId {
                if let probe = sessionProbe {
                    debugRow(label: "Statut réel session", value: probeLabel(probe), valueColor: probeColor(probe))
                }
                Button {
                    Task { await probeSession() }
                } label: {
                    HStack {
                        Text(isProbing ? "Vérification…" : "Tester la connexion bancaire")
                        if isProbing { Spacer(); ProgressView().scaleEffect(0.8) }
                    }
                    .font(.subheadline)
                    .foregroundStyle(isProbing ? AppDesign.captionColor : AppDesign.settingsBlue)
                }
                .disabled(isProbing)
            }

            Button("Rafraîchir tokens") { refreshTokens() }
                .font(.subheadline)
                .foregroundStyle(AppDesign.settingsBlue)

            #if DEBUG
            // Test visuel des bannières d'alerte sync (cycle : session expirée → sync incomplète → suppression bloquée).
            Button("🧪 Tester bannière incident sync") {
                let pid = profileManager.activeProfile.id.uuidString
                let kinds: [SyncIssueKind] = [.sessionExpired, .fetchFailed, .massDeletionBlocked]
                let next = kinds[debugIssueIndex % kinds.count]
                debugIssueIndex += 1
                SyncHealthStore.record(next, detail: "test", profileId: pid)
                HapticService.mediumTap()
            }
            .font(.subheadline)
            .foregroundStyle(.purple)
            Button("🧪 Effacer bannière incident sync") {
                SyncHealthStore.clear(profileId: profileManager.activeProfile.id.uuidString)
            }
            .font(.subheadline)
            .foregroundStyle(.purple)
            #endif
        } header: { sectionHeader("Session & Tokens (Keychain)") }
        footer: {
            Text("« Tester la connexion » interroge Enable Banking pour le profil actif : 401/EXPIRED = session morte, reconnexion requise. Le JWT Finary expire régulièrement (reconnecte-toi dans Finary si absent/expiré).")
                .font(.caption).foregroundStyle(AppDesign.captionColor)
        }
        .appRowBackground()
    }

    private var dashboardLifecycleSection: some View {
        Section {
            debugRow(label: "initialSyncDone", value: vmInitialSyncDone ? "true" : "false", valueColor: vmInitialSyncDone ? AppDesign.emerald : .orange)
            debugRow(label: "hasAppeared", value: vmHasAppeared ? "true" : "false")
            debugRow(label: "dashboardVisible", value: vmDashboardVisible ? "true" : "false")
            debugRow(label: "displayBalance", value: String(format: "%.2f €", vmDisplayBalance))
            debugRow(label: "autoSyncRunning", value: vmAutoSyncRunning ? "OUI" : "non", valueColor: vmAutoSyncRunning ? .orange : AppDesign.captionColor)
            debugRow(label: "sceneRefreshRunning", value: vmSceneRefreshRunning ? "OUI" : "non", valueColor: vmSceneRefreshRunning ? .orange : AppDesign.captionColor)
            Button("Rafraîchir état VM") { refreshVMState() }
                .font(.subheadline)
                .foregroundStyle(AppDesign.settingsBlue)
        } header: { sectionHeader("Cycle de vie Dashboard") }
        .appRowBackground()
    }

    private var memorySection: some View {
        Section {
            HStack {
                Text("RAM utilisée")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.titleColor)
                Spacer()
                Text(String(format: "%.1f Mo", memoryMB))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(memoryMB > 200 ? .orange : AppDesign.captionColor)
            }
        } header: { sectionHeader("Mémoire") }
        footer: {
            Text("Mise à jour toutes les 2 secondes. Attention si > 200 Mo.")
                .font(.caption).foregroundStyle(AppDesign.captionColor)
        }
        .appRowBackground()
    }

    private var cacheResetSection: some View {
        Section {
            Button("Réinitialiser métriques sync") {
                ["debugLastFetchDuration", "debugLastFetchMode", "debugLastFetchDate", "debugLastFetchAccountCount"]
                    .forEach { UserDefaults.standard.removeObject(forKey: $0) }
                refreshSyncMetrics()
                HapticService.mediumTap()
            }
            .font(.subheadline)
            .foregroundStyle(AppDesign.settingsBlue)

            Button("Effacer le JWT Finary", role: .destructive) { confirmClearFinary = true }
                .font(.subheadline)
                .confirmationDialog("Effacer le JWT Finary ?", isPresented: $confirmClearFinary, titleVisibility: .visible) {
                    Button("Effacer", role: .destructive) {
                        KeychainHelper.deleteFinaryJWT()
                        refreshTokens()
                        HapticService.mediumTap()
                    }
                }

            Button("Effacer les tokens Enable Banking", role: .destructive) { confirmClearEB = true }
                .font(.subheadline)
                .confirmationDialog("Effacer les tokens Enable Banking ?", isPresented: $confirmClearEB, titleVisibility: .visible) {
                    Button("Effacer", role: .destructive) {
                        let pid = profileManager.activeProfile.id.uuidString
                        _ = KeychainHelper.deleteEBAppId(profileId: pid)
                        _ = KeychainHelper.deleteEBPrivateKey(profileId: pid)
                        _ = KeychainHelper.deleteEBSessionId(profileId: pid)
                        refreshTokens()
                        HapticService.mediumTap()
                    }
                }

            Button("Purger transactions > 6 mois", role: .destructive) { confirmPurgeTx = true }
                .font(.subheadline)
                .confirmationDialog("Supprimer les transactions de plus de 6 mois ?", isPresented: $confirmPurgeTx, titleVisibility: .visible) {
                    Button("Purger", role: .destructive) { purgeOldTransactions() }
                }

            if let result = purgeResult {
                Text(result)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppDesign.captionColor)
            }
        } header: { sectionHeader("Cache & Reset") }
        footer: {
            Text("Effacer les tokens force une reconnexion aux services. La purge des transactions est irréversible.")
                .font(.caption).foregroundStyle(AppDesign.captionColor)
        }
        .appRowBackground()
    }

    private var enableBankingAPIDebugSection: some View {
        Section {
            Button {
                Task { await generateEnableBankingAPIDebugReport() }
            } label: {
                HStack(spacing: 8) {
                    if isEnableBankingAPIDebugLoading {
                        ProgressView().tint(AppDesign.accent)
                    } else {
                        Image(systemName: "network")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text(isEnableBankingAPIDebugLoading ? "R\u{00E9}cup\u{00E9}ration API en cours\u{2026}" : "Capturer les transactions brutes de l\u{2019}API")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(AppDesign.accent)
            }
            .buttonStyle(.plain)
            .disabled(isEnableBankingAPIDebugLoading)

            if !enableBankingAPIDebugReport.isEmpty {
                Button {
                    showEnableBankingAPIDebugSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Ouvrir le rapport API complet")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(AppDesign.accent)
                }
                .buttonStyle(.plain)
            }

            // Import déterministe : full sync 2 ans, awaité ici (non annulable par le cycle de vie de l'app).
            Button {
                Task { await forceFullResync() }
            } label: {
                HStack(spacing: 8) {
                    if isForceResyncing {
                        ProgressView().tint(AppDesign.accent)
                    } else {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text(isForceResyncing ? "Resync en cours\u{2026}" : "Forcer resync historique complet (2 ans)")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(AppDesign.accent)
            }
            .buttonStyle(.plain)
            .disabled(isForceResyncing)

            if let res = forceResyncResult {
                Text(res)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppDesign.captionColor)
            }
        } header: { sectionHeader("Debug API banque") }
        .appRowBackground()
    }

    private var upcomingDebugSection: some View {
        Section {
            Button {
                loadUpcomingEngineDebug()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "ladybug")
                        .font(.system(size: 13, weight: .semibold))
                    Text("G\u{00E9}n\u{00E9}rer rapport Accueil (transactions \u{00E0} venir)")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(AppDesign.accent)
            }
            .buttonStyle(.plain)

            if !upcomingEngineDebugText.isEmpty {
                Button {
                    showUpcomingDebugSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Ouvrir le rapport complet")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(AppDesign.accent)
                }
                .buttonStyle(.plain)

                Text(upcomingEngineDebugText)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(AppDesign.captionColor)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: { sectionHeader("Debug Accueil") }
        .appRowBackground()
    }

    private var databaseSection: some View {
        Section {
            debugRow(label: "Transactions", value: "\(transactionCount)")
            debugRow(label: "Comptes", value: "\(accountCount)")
            debugRow(label: "Profil actif", value: profileManager.activeProfile.name)
            if let last = lastSyncDate {
                debugRow(label: "Dernière sync", value: last.formatted(date: .abbreviated, time: .shortened))
            }
            Button("Rafraîchir les stats") { refreshStats() }
                .font(.subheadline)
                .foregroundStyle(AppDesign.settingsBlue)
        } header: { sectionHeader("Base de données") }
        .appRowBackground()
    }

    private var salaryPeriodsSection: some View {
        Section {
            if salaryDates.isEmpty {
                Text("Aucune période détectée")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
            } else {
                ForEach(Array(salaryDates.prefix(12).enumerated()), id: \.offset) { index, date in
                    HStack {
                        Text(index == 0 ? "Période actuelle" : "Période −\(index)")
                            .font(.subheadline)
                            .foregroundStyle(index == 0 ? AppDesign.emerald : AppDesign.titleColor)
                        Spacer()
                        Text(date.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            }
        } header: { sectionHeader("Périodes salariales (12 dernières)") }
        .appRowBackground()
    }

    // MARK: - Helpers

    @ViewBuilder
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(AppDesign.captionColor)
            .textCase(nil)
    }

    private func debugRow(label: String, value: String, valueColor: Color? = nil) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(AppDesign.titleColor)
            Spacer()
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(valueColor ?? AppDesign.captionColor)
        }
    }

    // MARK: - Data refresh

    private func refreshAll() {
        refreshSyncMetrics()
        refreshTokens()
        refreshVMState()
        refreshStats()
        memoryMB = currentMemoryMB()
    }

    private func refreshSyncMetrics() {
        lastFetchDuration = UserDefaults.standard.double(forKey: "debugLastFetchDuration")
        lastFetchMode = UserDefaults.standard.string(forKey: "debugLastFetchMode") ?? "—"
        lastFetchAccountCount = UserDefaults.standard.integer(forKey: "debugLastFetchAccountCount")
        lastFetchDate = UserDefaults.standard.object(forKey: "debugLastFetchDate") as? Date
    }

    private func refreshTokens() {
        let pid = profileManager.activeProfile.id.uuidString
        if let jwt = KeychainHelper.loadFinaryJWT() {
            hasFinaryJWT = true
            finaryJWTExpiry = jwtExpiry(from: jwt)
        } else {
            hasFinaryJWT = false
            finaryJWTExpiry = nil
        }
        hasEBAppId = KeychainHelper.loadEBAppId() != nil
        hasEBPrivateKey = KeychainHelper.loadEBPrivateKey() != nil
        hasEBSessionId = KeychainHelper.loadEBSessionId(profileId: pid) != nil
    }

    // MARK: - Resync historique forcé

    @MainActor
    private func forceFullResync() async {
        guard !isForceResyncing else { return }
        isForceResyncing = true
        forceResyncResult = "Démarrage…"
        defer { isForceResyncing = false }

        let pid = profileManager.activeProfile.id.uuidString
        let result = await EnableBankingService.syncAccountsAndTransactions(
            modelContext: modelContext,
            profileId: pid,
            forceHistory: true,
            onProgress: { msg, val in
                Task { @MainActor in forceResyncResult = "\(msg) (\(Int(val * 100))%)" }
            }
        )
        switch result {
        case .success(let r):
            modelContext.safeSave(origin: "forceFullResync")
            forceResyncResult = "OK · \(r.imported.count) importée(s), \(r.skipped) ignorée(s)"
            HapticService.syncCompleted()
            refreshStats()
        case .failure(let err):
            forceResyncResult = "ÉCHEC : \(err.localizedDescription)"
            HapticService.error()
        }
    }

    // MARK: - Sonde live de session EB

    private func probeSession() async {
        isProbing = true
        defer { isProbing = false }
        let pid = profileManager.activeProfile.id.uuidString
        let result = await EnableBankingService.checkSessionStatus(profileId: pid)
        sessionProbe = result
        if case .expired = result {
            profileManager.postImportNeedsReconnect = true
            UserDefaults.standard.set(true, forKey: TabBadgeKeys.scopedParametresKey)
            HapticService.error()
        } else if case .authError = result {
            HapticService.error()
        } else if result.isUsable {
            HapticService.syncCompleted()
        }
    }

    private func probeLabel(_ probe: EnableBankingService.SessionProbe) -> String {
        switch probe {
        case .valid(let until):
            if let until {
                let days = max(0, Calendar.current.dateComponents([.day], from: Date(), to: until).day ?? 0)
                return "Valide · \(days) j (\(until.formatted(date: .abbreviated, time: .omitted)))"
            }
            return "Valide ✓"
        case .expired(let status):
            return "EXPIRÉE (\(status))"
        case .noSession:
            return "Aucune session"
        case .notConfigured:
            return "Config incomplète"
        case .authError:
            return "Échec auth app (clé/app_id)"
        case .networkError(let msg):
            return "Indéterminé : \(msg)"
        }
    }

    private func probeColor(_ probe: EnableBankingService.SessionProbe) -> Color {
        switch probe {
        case .valid: return AppDesign.emerald
        case .expired, .authError: return .red
        case .noSession, .notConfigured, .networkError: return .orange
        }
    }

    private func refreshVMState() {
        let vm = DashboardViewModel.retainedViewModel(forProfileId: profileManager.activeProfile.id)
        vmInitialSyncDone = vm.initialSyncDone
        vmHasAppeared = vm.hasAppeared
        vmDashboardVisible = vm.dashboardContentVisible
        vmDisplayBalance = vm.displayBalance
        vmAutoSyncRunning = vm.isOnAppearAutoSyncRunning
        vmSceneRefreshRunning = vm.isSceneLifecycleRefreshRunning
    }

    private func refreshStats() {
        let txDesc = FetchDescriptor<Transaction>()
        transactionCount = (try? modelContext.fetchCount(txDesc)) ?? 0
        let accDesc = FetchDescriptor<Account>()
        accountCount = (try? modelContext.fetchCount(accDesc)) ?? 0
        lastSyncDate = UserDefaults.standard.object(
            forKey: ProfileStore.defaultsKey("lastRefreshDate")
        ) as? Date
        let pid = profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile)
        salaryDates = SalaryDetection.monthPeriodStartDates(
            from: modelContext,
            salaryDay: profileManager.effectiveSalaryDay(),
            defaultsProfileId: pid
        )
    }

    private func startMemoryTimer() {
        memoryMB = currentMemoryMB()
        memoryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            memoryMB = currentMemoryMB()
        }
    }

    private func purgeOldTransactions() {
        let cutoff = Calendar.current.date(byAdding: .month, value: -6, to: Date()) ?? Date()
        var desc = FetchDescriptor<Transaction>()
        desc.predicate = #Predicate { $0.date < cutoff }
        do {
            let old = try modelContext.fetch(desc)
            let count = old.count
            old.forEach { modelContext.delete($0) }
            try modelContext.save()
            purgeResult = "\(count) transaction(s) supprimée(s)"
            refreshStats()
            HapticService.syncCompleted()
        } catch {
            purgeResult = "Erreur : \(error.localizedDescription)"
        }
    }

    // MARK: - Memory

    private func currentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }

    // MARK: - Debug API & Accueil

    private func loadUpcomingEngineDebug() {
        var descriptor = FetchDescriptor<Account>(sortBy: [SortDescriptor(\.sortOrder)])
        descriptor.fetchLimit = 500
        let accounts = (try? modelContext.fetch(descriptor)) ?? []
        let currentIds = Set(accounts.filter { !$0.isHidden && !$0.isSavings }.map(\.id))
        let vm = DashboardViewModel()
        _ = vm.fetchUpcomingAndPastKeys(context: modelContext, currentAccountIds: currentIds)
        upcomingEngineDebugText = vm.upcomingDebugInfoText
    }

    @MainActor
    private func generateEnableBankingAPIDebugReport() async {
        guard !isEnableBankingAPIDebugLoading else { return }
        isEnableBankingAPIDebugLoading = true
        defer { isEnableBankingAPIDebugLoading = false }

        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateStyle = .short
        df.timeStyle = .short

        let since = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        var lines: [String] = []
        lines.append("=== DEBUG API ENABLE BANKING ===")
        lines.append("Date: \(df.string(from: Date()))")
        lines.append("Profil: \(profileManager.activeProfile.name)")
        lines.append("Fenetre: 30 jours")
        lines.append("")

        let (accounts, matchedByName) = BankingSyncDiagnostics.enableBankingAccountsForDiagnostics()
        if accounts.isEmpty {
            lines.append("Aucun compte Enable Banking en cache.")
            enableBankingAPIDebugReport = lines.joined(separator: "\n")
            showEnableBankingAPIDebugSheet = true
            return
        }
        if !matchedByName {
            lines.append("Note: aucun libelle Boursorama detecte, dump de tous les comptes EB.")
            lines.append("")
        }

        // Vue d'ensemble des comptes locaux et de leur lien EB (détecte un finaryAccountId périmé après re-auth).
        let localAccounts = (try? modelContext.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\Account.sortOrder)]))) ?? []
        let cachedUids = Set(accounts.map(\.uid))
        lines.append("=== COMPTES LOCAUX (\(localAccounts.count)) ===")
        for acc in localAccounts {
            let fid = acc.finaryAccountId ?? ""
            let linkState: String
            if fid.isEmpty { linkState = "DÉTACHÉ (finaryId nil)" }
            else if cachedUids.contains(fid) { linkState = "lié ✓" }
            else { linkState = "LIEN PÉRIMÉ (uid absent du cache)" }
            lines.append("• \(acc.name) | tx=\(acc.transactions.count) | finaryId=\(fid.isEmpty ? "—" : fid) | \(linkState) | hidden=\(acc.isHidden)")
        }
        lines.append("")

        for eb in accounts {
            lines.append("-----")
            lines.append("Compte: \(eb.name ?? "N/A")")
            lines.append("UID: \(eb.uid)")
            let linkedLocal = localAccounts.first { $0.finaryAccountId == eb.uid }
            lines.append("Compte local lié: \(linkedLocal.map { "\($0.name) (tx=\($0.transactions.count))" } ?? "AUCUN — transactions seront ignorées (guard ligne 662)")")
            let thirtyDaysResult = await EnableBankingService.fetchTransactions(accountUid: eb.uid, dateFrom: since, dateTo: nil)
            let allRangeResult = await EnableBankingService.fetchTransactions(accountUid: eb.uid, dateFrom: nil, dateTo: nil)

            switch (thirtyDaysResult, allRangeResult) {
            case (.success(let tx30), .success(let txAll)):
                let deduped30 = BankingSyncDiagnostics.dedupeStableIds(tx30, accountUid: eb.uid)
                let dedupedAll = BankingSyncDiagnostics.dedupeStableIds(txAll, accountUid: eb.uid)
                let status30 = Dictionary(grouping: deduped30, by: { ($0.status ?? "nil").uppercased() }).mapValues(\.count)
                let statusAll = Dictionary(grouping: dedupedAll, by: { ($0.status ?? "nil").uppercased() }).mapValues(\.count)
                lines.append("API 30j brut: \(tx30.count) | dedupe: \(deduped30.count) | statuts: \(status30)")
                lines.append("API all brut: \(txAll.count) | dedupe: \(dedupedAll.count) | statuts: \(statusAll)")

                if case .success(let rawJSON) = await EnableBankingService.fetchTransactionsRawListDebug(accountUid: eb.uid, dateFrom: since, dateTo: nil, maxPages: 8) {
                    let rawLower = rawJSON.lowercased()
                    let hasPdng = rawLower.contains("pdng")
                    let hasOthr = rawLower.contains("othr")
                    let hasPendingWord = rawLower.contains("pending")
                    lines.append("RAW JSON contient pdng=\(hasPdng) | othr=\(hasOthr) | pending=\(hasPendingWord)")
                    // Solde après opération : permettrait un reliquat exact (solde juste avant le salaire).
                    let balanceAfterFilled = rawLower.components(separatedBy: "\"balance_after_transaction\"").dropFirst()
                        .filter { !$0.drop(while: { $0 == " " || $0 == ":" }).hasPrefix("null") }.count
                    lines.append("balance_after_transaction renseigné : \(balanceAfterFilled) opération(s)")
                }

                for tx in deduped30.prefix(80) {
                    let amount = String(format: "%.2f", tx.parsedAmount)
                    let date = df.string(from: tx.parsedDate)
                    let status = tx.status ?? "nil"
                    let stable = tx.stableExternalId(accountUid: eb.uid)
                    let reference = tx.entryReference ?? tx.transactionId ?? "nil"
                    let label = tx.label.replacingOccurrences(of: "\n", with: " ")
                    lines.append("\(date) | \(status) | \(amount) | ref=\(reference) | id=\(stable)")
                    lines.append("  \(label)")
                }
            case (.failure(let error), _):
                lines.append("Erreur API (30j): \(error.localizedDescription)")
            case (_, .failure(let error)):
                lines.append("Erreur API (all): \(error.localizedDescription)")
            }
            lines.append("")
        }

        enableBankingAPIDebugReport = lines.joined(separator: "\n")
        showEnableBankingAPIDebugSheet = true
    }

    // MARK: - JWT decode

    private func jwtExpiry(from jwt: String) -> Date? {
        let parts = jwt.split(separator: ".").map(String.init)
        guard parts.count == 3 else { return nil }
        var b64 = parts[1]
        let rem = b64.count % 4
        if rem != 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let data = Data(base64Encoded: b64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = json["exp"] as? TimeInterval else { return nil }
        return Date(timeIntervalSince1970: exp)
    }
}
