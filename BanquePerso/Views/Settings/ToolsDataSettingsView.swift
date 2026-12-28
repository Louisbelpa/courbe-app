import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

// Types pour l'import JSON (UTI) — partagé entre la liste locale et le sélecteur UIKit.
private enum BackupImportUTTypes {
    static let documentPicker: [UTType] = {
        let jsonByExt = UTType(filenameExtension: "json") ?? .json
        return [.json, .plainText, .text, .data, jsonByExt, .item]
    }()
}

struct ToolsDataSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager

    /// Évite `@Query` sur tout l'historique : avec une grosse sauvegarde importée, ça gelait l'écran des réglages.
    @State private var transactionCountForShare: Int = 0
    /// Fichier à partager (CSV ou sauvegarde) : la feuille s'ouvre avec lui, jamais avant qu'il existe.
    @State private var sharedFile: SharedFile?
    @State private var exportError: String?
    @State private var showUIKitDocumentPicker = false
    @State private var importResult: String?
    @State private var showImportAlert = false
    /// Données du fichier sélectionné, en attente de confirmation.
    @State private var pendingImportData: Data? = nil
    /// Aperçu parsé du backup (profils, transactions) — affiché dans l'alerte de confirmation.
    @State private var pendingImportPreview: BackupService.BackupPreview? = nil
    @State private var showImportConfirmAlert = false

    var body: some View {
        List {
            Group {
            // MARK: - Outils
            Section {
                NavigationLink {
                    ProjetRootView()
                } label: {
                    HStack {
                        settingIcon("house.and.flag.fill", color: AppDesign.settingsGold)
                        Text("Projet immo & \u{00E9}pargne")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
                NavigationLink {
                    SavingsGoalsView()
                } label: {
                    HStack {
                        settingIcon("target", color: AppDesign.settingsMint)
                        Text("Objectifs d\u{2019}\u{00E9}pargne")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
                NavigationLink {
                    RecurrenceDetectorView()
                } label: {
                    HStack {
                        settingIcon("repeat.circle.fill", color: AppDesign.settingsMauve)
                        Text("D\u{00E9}tecter les r\u{00E9}currences")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
                NavigationLink {
                    SharedAccountView(profile: profileManager.activeProfile)
                } label: {
                    HStack {
                        settingIcon("person.2.fill", color: AppDesign.settingsPurple)
                        Text("Partage du compte joint")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
                NavigationLink {
                    PDFExportView()
                } label: {
                    HStack {
                        settingIcon("doc.text.fill", color: AppDesign.settingsPeach)
                        Text("Relev\u{00E9} mensuel PDF")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
                NavigationLink {
                    HiddenTransactionsView()
                } label: {
                    HStack {
                        settingIcon("eye.slash.fill", color: AppDesign.captionColor)
                        Text("Transactions masqu\u{00E9}es")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }

                NavigationLink {
                    TransactionsDiagnosticsView()
                } label: {
                    HStack {
                        settingIcon("gearshape.2.fill", color: AppDesign.settingsTeal)
                        Text("Analyses avanc\u{00E9}es")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                        Spacer()
                    }
                }
            } header: {
                settingsSectionHeader("Outils")
            } footer: {
                Text("Objectifs d\u{2019}\u{00E9}pargne, d\u{00E9}tection de r\u{00E9}currences, export PDF et gestion des transactions masqu\u{00E9}es.")
            }

            // MARK: - Donn\u{00E9}es
            Section {
                Button {
                    Task {
                        // Contexte dédié : celui de l'écran ne doit pas être lu hors du thread principal.
                        let container = modelContext.container
                        let csv = await Task.detached(priority: .userInitiated) {
                            let ctx = ModelContext(container)
                            let desc = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
                            let txs = (try? ctx.fetch(desc)) ?? []
                            return Self.buildCSV(from: txs)
                        }.value
                        let tmp = FileManager.default.temporaryDirectory
                            .appendingPathComponent("BanquePerso_transactions.csv")
                        do {
                            try csv.write(to: tmp, atomically: true, encoding: .utf8)
                            sharedFile = SharedFile(url: tmp)
                        } catch {
                            AppLogger.data.error("Export CSV impossible : \(error.localizedDescription)")
                            exportError = "Impossible de créer le fichier CSV. Réessayez."
                        }
                    }
                } label: {
                    HStack {
                        settingIcon("square.and.arrow.up", color: AppDesign.settingsCyan)
                        Text("Exporter toutes les transactions (CSV)")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                        Spacer()
                        Text("\(transactionCountForShare)")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }

                Button {
                    if let url = BackupService.exportToTempFile(profileManager: profileManager) {
                        sharedFile = SharedFile(url: url)
                    } else {
                        exportError = "Impossible de créer la sauvegarde. Réessayez."
                    }
                } label: {
                    HStack {
                        settingIcon("arrow.down.doc.fill", color: AppDesign.settingsTeal)
                        Text("Exporter sauvegarde compl\u{00E8}te (JSON)")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }

                Button {
                    showUIKitDocumentPicker = true
                } label: {
                    HStack {
                        settingIcon("folder.fill", color: AppDesign.settingsBlue)
                        Text("Importer JSON depuis Fichiers\u{2026}")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }

                AutoBackupStatusRow()
            } header: {
                settingsSectionHeader("Donn\u{00E9}es")
            } footer: {
                Text("Export manuel : tous les profils (format v2). Import : remplace tous les profils et donn\u{00E9}es.\nBackup auto : sauvegarde quotidienne locale dans l\u{2019}app (7 fichiers conserv\u{00E9}s, accessibles via l\u{2019}app Fichiers).")
            }
            }
            .appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Outils & Donn\u{00E9}es")
        .appPageHeader()
        .sheet(item: $sharedFile) { file in
            ShareSheet(items: [file.url])
        }
        .alert("Export impossible", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(exportError ?? "")
        }
        .fullScreenCover(isPresented: $showUIKitDocumentPicker) {
            BackupJSONDocumentPicker(
                onPick: { url in
                    showUIKitDocumentPicker = false
                    // Lecture + preview synchrones — fichier local copié (asCopy: true), rapide
                    let data = try? Data(contentsOf: url)
                    pendingImportData = data
                    pendingImportPreview = data.flatMap { BackupService.previewBackup(data: $0) }
                    showImportConfirmAlert = true
                },
                onCancel: {
                    showUIKitDocumentPicker = false
                }
            )
            .ignoresSafeArea()
        }
        .alert("Importer et remplacer ?", isPresented: $showImportConfirmAlert) {
            Button("Annuler", role: .cancel) {
                pendingImportData = nil
                pendingImportPreview = nil
            }
            Button("Importer et remplacer", role: .destructive) {
                if let data = pendingImportData {
                    let preview = pendingImportPreview
                    pendingImportData = nil
                    pendingImportPreview = nil
                    performImportWithAutoBackup(data: data, preview: preview)
                }
            }
        } message: {
            Text(confirmAlertMessage)
        }
        .alert("Import JSON", isPresented: $showImportAlert) {
            Button("OK") {}
        } message: {
            Text(importResult ?? "")
        }
        .task(id: profileManager.activeProfile.id) {
            await refreshCSVExportData()
        }
        .onChange(of: profileManager.syncState) { oldState, newState in
            if case .backupImportFinished = oldState, newState == .idle {
                Task { await refreshCSVExportData() }
            }
        }
    }

    // MARK: - Alert message

    private var confirmAlertMessage: String {
        var lines: [String] = []
        if let preview = pendingImportPreview {
            if preview.profileCount > 1 {
                let names = preview.profileNames.isEmpty
                    ? "\(preview.profileCount) profils"
                    : preview.profileNames.joined(separator: ", ")
                lines.append("\(preview.profileCount) profils : \(names)")
            }
            lines.append("\(preview.totalTransactions) transactions")
            if let projet = preview.projet { lines.append(projet) }
            if let date = preview.exportDate {
                let df = DateFormatter()
                df.locale = Locale(identifier: "fr_FR")
                df.dateStyle = .medium
                df.timeStyle = .short
                lines.append("Export\u{00E9} le \(df.string(from: date))")
            }
            lines.append("")
        }
        lines.append("Vos donn\u{00E9}es actuelles seront sauvegard\u{00E9}es dans Fichiers avant l\u{2019}import.")
        return lines.joined(separator: "\n")
    }

    // MARK: - Import

    private func refreshCSVExportData() async {
        await Task.yield()
        let countDesc = FetchDescriptor<Transaction>()
        transactionCountForShare = (try? modelContext.fetchCount(countDesc)) ?? 0
    }

    /// Génère un backup de sécurité daté dans Documents, puis lance l'import.
    private func performImportWithAutoBackup(data: Data, preview: BackupService.BackupPreview?) {
        Task {
            profileManager.syncState = .backupImporting(message: "Cr\u{00E9}ation du backup de s\u{00E9}curit\u{00E9}\u{2026}")
            await Task.yield()

            // Backup auto dans Documents (Fichiers \u2192 Sur mon iPhone \u2192 Ma banque)
            let df = DateFormatter()
            df.locale = Locale(identifier: "fr_FR")
            df.dateFormat = "yyyy-MM-dd_HH-mm"
            let autoBackupFileName = "backup_avant_import_\(df.string(from: .now)).json"

            let autoBackupSrc = BackupService.exportToTempFile(profileManager: profileManager)
            if let src = autoBackupSrc {
                let destName = autoBackupFileName
                await Task.detached(priority: .userInitiated) {
                    let fm = FileManager.default
                    guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
                    let dest = docs.appendingPathComponent(destName)
                    try? fm.copyItem(at: src, to: dest)
                    AppLogger.data.info("Backup auto pr\u{00E9}-import : \(destName)")
                }.value
            }

            profileManager.syncState = .backupImporting(message: "Lecture du fichier\u{2026}")
            await Task.yield()

            guard !data.isEmpty else {
                profileManager.syncState = .idle
                importResult = "Fichier vide ou illisible."
                showImportAlert = true
                HapticService.error()
                return
            }

            let importRes = await BackupService.importBackup(
                data: data,
                profileManager: profileManager,
                singleProfileContext: modelContext
            )

            switch importRes {
            case .success(let r):
                profileManager.syncState = .backupImporting(message: "Finalisation\u{2026}")
                HapticService.syncCompleted()
                await stabilizeUIAfterBackupImport()

                // Détecter si une reconnexion bancaire est nécessaire post-import
                let needsReconnect = !EnableBankingService.hasSession && !FinaryAPIService.hasStoredToken
                profileManager.postImportNeedsReconnect = needsReconnect
                if needsReconnect {
                    // Pastille rouge sur l'onglet Paramètres
                    UserDefaults.standard.set(true, forKey: TabBadgeKeys.scopedParametresKey)
                    NotificationCenter.default.post(name: NSNotification.Name("reloadTabBadges"), object: nil)
                }

                profileManager.syncState = .backupImportFinished(
                    result: r,
                    autoBackupFileName: autoBackupSrc != nil ? autoBackupFileName : nil
                )
            case .failure(let e):
                profileManager.syncState = .error("Import : \(e.localizedDescription)")
                HapticService.error()
            }
        }
    }

    /// Garde l'overlay le temps que SwiftUI/SwiftData traitent les mises à jour post-import.
    private func stabilizeUIAfterBackupImport() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(300))
    }

    // MARK: - Export CSV

    nonisolated private static func buildCSV(from allTransactions: [Transaction]) -> String {
        var lines = ["Date,Libell\u{00E9},Montant,Type,Cat\u{00E9}gorie,Note,Compte"]
        lines.reserveCapacity(allTransactions.count + 1)
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateFormat = "dd/MM/yyyy"
        for tx in allTransactions {
            let date = df.string(from: tx.date)
            let label = tx.displayTitle.replacingOccurrences(of: "\"", with: "\"\"")
            let amount = String(format: "%.2f", tx.amount)
            let type_ = tx.type == .expense ? "D\u{00E9}pense" : "Revenu"
            let cat = (tx.type == .expense ? tx.category?.name : tx.incomeSource?.label) ?? ""
            let note = tx.note.replacingOccurrences(of: "\"", with: "\"\"")
            let account = tx.account?.name ?? ""
            lines.append("\"\(date)\",\"\(label)\",\(amount),\"\(type_)\",\"\(cat)\",\"\(note)\",\"\(account)\"")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Sauvegarde auto (sous-vue pour alléger le type-check du body)

private struct AutoBackupStatusRow: View {
    private let backupCount = AutoBackupService.existingBackupURLs().count

    var body: some View {
        HStack {
            settingIcon("clock.arrow.2.circlepath", color: AppDesign.settingsMint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Sauvegarde automatique quotidienne")
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AppDesign.titleColor)
                if let last = AutoBackupService.lastBackupDate {
                    Text("Derni\u{00E8}re sauvegarde : \(last.formatted(.relative(presentation: .named)))")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                } else {
                    Text("Pas encore effectu\u{00E9}e")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }
            Spacer()
            if backupCount > 0 {
                Text("\(backupCount) fichier\(backupCount > 1 ? "s" : "")")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
            }
        }
    }
}

// MARK: - UIKit document picker (remplace fileImporter SwiftUI : tap sans effet sur certains iOS)

private struct BackupJSONDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: BackupImportUTTypes.documentPicker, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        let onCancel: () -> Void

        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { onPick(u) } else { onCancel() }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}

// MARK: - UIKit Share Sheet Wrapper

/// Fichier prêt à partager, à présenter avec `.sheet(item:)`. Avec `.sheet(isPresented:)` et une URL à part,
/// SwiftUI peut construire la feuille avant de voir l'URL : elle s'ouvre alors vide.
struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
