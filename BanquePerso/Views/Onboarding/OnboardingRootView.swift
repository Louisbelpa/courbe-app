import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers

// MARK: - Profile draft (mutable working copy during onboarding)

struct OBProfileDraft: Identifiable {
    let id: UUID
    var name: String
    var icon: String
    var theme: AccentTheme
    var showEpargne: Bool
    var showBourse: Bool
    /// Premier mot-clé employeur (peut être vide).
    var employerKeyword: String
    var ownerName: String
    var isImported: Bool
}

// MARK: - Navigation steps

private enum OBStep: Hashable {
    case profileIdentity(Int)
    case profileTheme(Int)
    case profileFeatures(Int)
    case profileOwner(Int)
}

// MARK: - Root View

struct OnboardingRootView: View {
    @Environment(ProfileManager.self) private var profileManager
    let onComplete: () -> Void

    @State private var path: [OBStep] = []
    @State private var drafts: [OBProfileDraft] = []

    // Import flow
    @State private var showDocumentPicker = false
    @State private var pendingData: Data? = nil
    @State private var importPreview: BackupService.BackupPreview? = nil
    @State private var showImportConfirm = false
    @State private var isImporting = false
    @State private var importError: String? = nil

    var body: some View {
        NavigationStack(path: $path) {
            OBWelcomeView(
                onScratch: {
                    drafts = makeDrafts(from: profileManager.profiles, isImported: false)
                    path.append(.profileIdentity(0))
                },
                onImport: { showDocumentPicker = true }
            )
            .navigationDestination(for: OBStep.self) { step in
                stepView(for: step)
            }
        }
        .fullScreenCover(isPresented: $showDocumentPicker) {
            OBDocumentPicker(
                onPick: { url in
                    showDocumentPicker = false
                    let data = try? Data(contentsOf: url)
                    pendingData = data
                    importPreview = data.flatMap { BackupService.previewBackup(data: $0) }
                    showImportConfirm = true
                },
                onCancel: { showDocumentPicker = false }
            )
            .ignoresSafeArea()
        }
        .alert("Importer cette sauvegarde ?", isPresented: $showImportConfirm) {
            Button("Annuler", role: .cancel) {
                pendingData = nil
                importPreview = nil
            }
            Button("Importer", role: .destructive) {
                if let data = pendingData {
                    pendingData = nil
                    importPreview = nil
                    Task { await runImport(data: data) }
                }
            }
        } message: {
            if let preview = importPreview {
                Text(importConfirmMessage(preview))
            } else {
                Text("Le fichier sera importé comme point de départ.")
            }
        }
        .alert("Erreur d\u{2019}import", isPresented: .init(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(importError ?? "")
        }
        .overlay {
            if isImporting {
                ZStack {
                    Color.black.opacity(0.45).ignoresSafeArea()
                    VStack(spacing: 16) {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.4)
                        Text("Import en cours\u{2026}")
                            .font(.system(.subheadline, design: .rounded, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(28)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
                }
            }
        }
    }

    // MARK: - Step view builder

    @ViewBuilder
    private func stepView(for step: OBStep) -> some View {
        switch step {
        case .profileIdentity(let i):
            if i < drafts.count {
                OBProfileIdentityView(
                    draft: $drafts[i],
                    index: i, total: drafts.count,
                    onNext: { path.append(.profileTheme(i)) }
                )
            }
        case .profileTheme(let i):
            if i < drafts.count {
                OBProfileThemeView(
                    draft: $drafts[i],
                    index: i, total: drafts.count,
                    onNext: { path.append(.profileFeatures(i)) }
                )
            }
        case .profileFeatures(let i):
            if i < drafts.count {
                OBProfileFeaturesView(
                    draft: $drafts[i],
                    index: i, total: drafts.count,
                    onNext: { path.append(.profileOwner(i)) }
                )
            }
        case .profileOwner(let i):
            if i < drafts.count {
                OBProfileOwnerView(
                    draft: $drafts[i],
                    index: i, total: drafts.count,
                    isLastProfile: i == drafts.count - 1,
                    onNext: { finishProfile(i) }
                )
            }
        }
    }

    // MARK: - Helpers

    private func makeDrafts(from profiles: [UserProfile], isImported: Bool) -> [OBProfileDraft] {
        profiles.map { p in
            OBProfileDraft(
                id: p.id,
                name: p.name,
                icon: p.icon,
                theme: ProfilePreferences.readAccentTheme(for: p.id),
                showEpargne: p.showEpargne,
                showBourse: p.showBourse,
                employerKeyword: SalaryDetection.customKeywords(for: p.id).first ?? "",
                ownerName: SavingsOwnerStore.ownerName(for: p.id) ?? "",
                isImported: isImported
            )
        }
    }

    private func finishProfile(_ index: Int) {
        let next = index + 1
        if next < drafts.count {
            path.append(.profileIdentity(next))
        } else {
            completeOnboarding()
        }
    }

    private func runImport(data: Data) async {
        isImporting = true
        let context = ModelContext(profileManager.activeContainer)
        let result = await BackupService.importBackup(
            data: data,
            profileManager: profileManager,
            singleProfileContext: context
        )
        // Reset syncState — l'overlay de ContentView ne doit pas s'afficher pendant l'onboarding
        profileManager.syncState = .idle
        isImporting = false

        switch result {
        case .success:
            drafts = makeDrafts(from: profileManager.profiles, isImported: true)
            path.append(.profileIdentity(0))
        case .failure(let e):
            importError = e.localizedDescription
        }
    }

    private func completeOnboarding() {
        // Appliquer tous les drafts → ProfileStore + UserDefaults
        for draft in drafts {
            if var profile = ProfileStore.shared.profiles.first(where: { $0.id == draft.id }) {
                profile.name = draft.name
                profile.icon = draft.icon
                profile.showEpargne = draft.showEpargne
                profile.showBourse = draft.showBourse
                ProfileStore.shared.update(profile)
            }
            // Thème
            UserDefaults.standard.set(
                draft.theme.rawValue,
                forKey: "\(ThemeStore.key)_\(draft.id.uuidString)"
            )
            // Mots-clés employeur
            let kw = draft.employerKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(
                kw.isEmpty ? [] : [kw],
                forKey: ProfileStore.defaultsKey(UserDefaultsKeys.customSalaryKeywords, profileId: draft.id)
            )
            // Nom du titulaire
            SavingsOwnerStore.setOwnerName(draft.ownerName.isEmpty ? nil : draft.ownerName, for: draft.id)
        }

        // Synchroniser le profileManager
        profileManager.profiles = ProfileStore.shared.profiles
        if let updated = ProfileStore.shared.profiles.first(where: { $0.id == profileManager.activeProfile.id }) {
            profileManager.activeProfile = updated
        }

        // Synchroniser le thème du profil actif
        if let activeDraft = drafts.first(where: { $0.id == profileManager.activeProfile.id }) {
            ThemeStore.current = activeDraft.theme
        }

        UserDefaults.standard.set(true, forKey: UserDefaultsKeys.onboardingCompleted)
        onComplete()
    }

    private func importConfirmMessage(_ preview: BackupService.BackupPreview) -> String {
        var lines: [String] = []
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
            lines.append("Export\u{00E9} le \(df.string(from: date))")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Welcome Screen

private struct OBWelcomeView: View {
    let onScratch: () -> Void
    let onImport: () -> Void

    var body: some View {
        ZStack {
            AppDesign.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // Zone hero
                VStack(spacing: 20) {
                    Spacer()

                    Image(systemName: "building.columns.fill")
                        .font(.system(size: 68, weight: .semibold))
                        .foregroundStyle(AppDesign.accent)
                        .padding(.bottom, 4)

                    VStack(spacing: 8) {
                        Text("Ma banque")
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .foregroundStyle(AppDesign.titleColor)

                        Text("Votre gestionnaire de budget personnel")
                            .font(.system(.subheadline, design: .rounded))
                            .foregroundStyle(AppDesign.captionColor)
                            .multilineTextAlignment(.center)
                    }

                    Spacer()
                }
                .frame(maxHeight: .infinity)

                // Choix
                VStack(spacing: 12) {
                    OBOptionCard(
                        icon: "arrow.down.doc.fill",
                        iconColor: AppDesign.settingsTeal,
                        title: "Importer une sauvegarde",
                        subtitle: "R\u{00E9}cup\u{00E9}rez vos donn\u{00E9}es depuis un fichier JSON.",
                        action: onImport
                    )

                    OBOptionCard(
                        icon: "plus.circle.fill",
                        iconColor: AppDesign.accent,
                        title: "D\u{00E9}marrer depuis z\u{00E9}ro",
                        subtitle: "Configurez votre espace personnel en quelques \u{00E9}tapes.",
                        action: onScratch
                    )
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 52)
            }
        }
        .navigationBarHidden(true)
    }
}

private struct OBOptionCard: View {
    let icon: String
    let iconColor: Color
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: { HapticService.lightTap(); action() }) {
            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                        .fill(iconColor.opacity(0.15))
                        .frame(width: 48, height: 48)
                    Image(systemName: icon)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(iconColor)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(.body, design: .rounded, weight: .semibold))
                        .foregroundStyle(AppDesign.titleColor)
                    Text(subtitle)
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(AppDesign.captionColor)
                        .multilineTextAlignment(.leading)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppDesign.captionColor)
            }
            .padding(16)
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Shared step layout

private struct OBStepLayout<Content: View>: View {
    let icon: String
    let iconColor: Color
    let title: String
    let subtitle: String
    let profileIndex: Int
    let profileTotal: Int
    let ctaLabel: String
    let ctaDisabled: Bool
    let onNext: () -> Void
    @ViewBuilder let content: () -> Content

    init(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        profileIndex: Int,
        profileTotal: Int,
        ctaLabel: String,
        ctaDisabled: Bool = false,
        onNext: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.icon = icon
        self.iconColor = iconColor
        self.title = title
        self.subtitle = subtitle
        self.profileIndex = profileIndex
        self.profileTotal = profileTotal
        self.ctaLabel = ctaLabel
        self.ctaDisabled = ctaDisabled
        self.onNext = onNext
        self.content = content
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            AppDesign.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 28) {
                    // En-tête profil (si multi-profils)
                    if profileTotal > 1 {
                        HStack {
                            Text("Profil \(profileIndex + 1) / \(profileTotal)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppDesign.captionColor)
                            Spacer()
                        }
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                    }

                    // Icône + titre
                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(iconColor.opacity(0.15))
                                .frame(width: 72, height: 72)
                            Image(systemName: icon)
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundStyle(iconColor)
                        }

                        VStack(spacing: 6) {
                            Text(title)
                                .font(.system(.title2, design: .rounded, weight: .bold))
                                .foregroundStyle(AppDesign.titleColor)
                                .multilineTextAlignment(.center)

                            Text(subtitle)
                                .font(.system(.subheadline, design: .rounded))
                                .foregroundStyle(AppDesign.captionColor)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.top, 8)

                    content()
                        .padding(.horizontal, 20)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 120) // espace pour le bouton fixe
            }

            // Bouton CTA fixe en bas
            VStack(spacing: 0) {
                Divider().opacity(0.4)
                Button(action: { HapticService.lightTap(); onNext() }) {
                    Text(ctaLabel)
                        .font(.system(.body, design: .rounded, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(ctaDisabled ? AppDesign.accentFill.opacity(0.4) : AppDesign.accentFill)
                        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                }
                .disabled(ctaDisabled)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 32)
                .background(AppDesign.background)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Step 1 : Identité profil (nom + icône)

private let obAvailableIcons: [(label: String, icon: String)] = [
    ("Personne",  "person.fill"),
    ("Groupe",    "person.2.fill"),
    ("Maison",    "house.fill"),
    ("Mallette",  "briefcase.fill"),
    ("Carte",     "creditcard.fill"),
    ("Cadeau",    "gift.fill"),
    ("Panier",    "cart.fill"),
    ("Immeuble",  "building.2.fill"),
    ("Dipl\u{00F4}me", "graduationcap.fill"),
    ("C\u{0153}ur",     "heart.fill"),
    ("\u{00C9}toile",    "star.fill"),
    ("Euro",      "eurosign.circle.fill"),
]

private struct OBProfileIdentityView: View {
    @Binding var draft: OBProfileDraft
    let index: Int
    let total: Int
    let onNext: () -> Void

    @FocusState private var isNameFocused: Bool

    private var title: String {
        if total == 1 {
            return draft.isImported ? "Confirmer le profil" : "Votre profil"
        }
        let displayName = draft.name.trimmingCharacters(in: .whitespaces)
        return displayName.isEmpty ? "Nouveau profil" : displayName
    }

    private var subtitle: String {
        draft.isImported
            ? "V\u{00E9}rifiez le nom et choisissez une ic\u{00F4}ne pour ce profil."
            : "Donnez un nom \u{00E0} ce profil et choisissez une ic\u{00F4}ne."
    }

    var body: some View {
        OBStepLayout(
            icon: draft.icon,
            iconColor: AppDesign.accent,
            title: title,
            subtitle: subtitle,
            profileIndex: index,
            profileTotal: total,
            ctaLabel: "Continuer",
            ctaDisabled: draft.name.trimmingCharacters(in: .whitespaces).isEmpty,
            onNext: { isNameFocused = false; onNext() }
        ) {
            VStack(spacing: 20) {
                // Champ nom
                VStack(alignment: .leading, spacing: 8) {
                    Text("Nom du profil")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppDesign.captionColor)
                        .padding(.leading, 4)

                    TextField("Ex\u{00A0}: Perso, Joint, Camille\u{2026}", text: $draft.name)
                        .font(.body)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(AppDesign.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                        .focused($isNameFocused)
                        .submitLabel(.done)
                        .onSubmit { isNameFocused = false }
                }

                // Grille icônes
                VStack(alignment: .leading, spacing: 8) {
                    Text("Ic\u{00F4}ne")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppDesign.captionColor)
                        .padding(.leading, 4)

                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6),
                        spacing: 10
                    ) {
                        ForEach(obAvailableIcons, id: \.icon) { item in
                            let isSelected = draft.icon == item.icon
                            Button {
                                draft.icon = item.icon
                                HapticService.selection()
                            } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                        .fill(isSelected ? AppDesign.accentFill : AppDesign.cardBackground)
                                    Image(systemName: item.icon)
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(isSelected ? .white : AppDesign.captionColor)
                                }
                                .frame(height: 50)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .background(AppDesign.cardBackground.opacity(0.5))
                    .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                }
            }
        }
        .onAppear { isNameFocused = false }
    }
}

// MARK: - Step 2 : Thème

private struct OBProfileThemeView: View {
    @Binding var draft: OBProfileDraft
    let index: Int
    let total: Int
    let onNext: () -> Void

    var body: some View {
        OBStepLayout(
            icon: "paintpalette.fill",
            iconColor: draft.theme.accent,
            title: "Th\u{00E8}me de couleur",
            subtitle: "Personnalisez l\u{2019}apparence de \"\(draft.name)\".",
            profileIndex: index,
            profileTotal: total,
            ctaLabel: "Continuer",
            onNext: onNext
        ) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3),
                spacing: 12
            ) {
                ForEach(AccentTheme.allCases) { theme in
                    let isSelected = draft.theme == theme
                    Button {
                        draft.theme = theme
                        HapticService.selection()
                    } label: {
                        VStack(spacing: 8) {
                            ZStack {
                                RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                    .fill(theme.accentFill)
                                    .frame(height: 60)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                            .stroke(
                                                isSelected ? AppDesign.titleColor.opacity(0.35) : Color.clear,
                                                lineWidth: 2.5
                                            )
                                    )

                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 22, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }

                            Text(theme.label)
                                .font(.caption.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? AppDesign.titleColor : AppDesign.captionColor)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Step 3 : Fonctionnalités

private struct OBProfileFeaturesView: View {
    @Binding var draft: OBProfileDraft
    let index: Int
    let total: Int
    let onNext: () -> Void

    var body: some View {
        OBStepLayout(
            icon: "slider.horizontal.3",
            iconColor: AppDesign.settingsMauve,
            title: "Fonctionnalit\u{00E9}s",
            subtitle: "Activez les modules \u{00E0} suivre pour \"\(draft.name)\".",
            profileIndex: index,
            profileTotal: total,
            ctaLabel: "Continuer",
            onNext: onNext
        ) {
            VStack(spacing: 0) {
                OBToggleRow(
                    icon: "banknote.fill",
                    iconColor: AppDesign.settingsMint,
                    title: "\u{00C9}pargne",
                    subtitle: "Objectifs d\u{2019}\u{00E9}pargne et virements Livret\u{00A0}A.",
                    isOn: $draft.showEpargne
                )
                Divider()
                    .padding(.leading, 68)
                OBToggleRow(
                    icon: "chart.line.uptrend.xyaxis",
                    iconColor: AppDesign.settingsCyan,
                    title: "Compte bourse",
                    subtitle: "Suivi de votre portefeuille d\u{2019}investissement.",
                    isOn: $draft.showBourse
                )
            }
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
        }
    }
}

private struct OBToggleRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                    .fill(iconColor.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(iconColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.body, design: .rounded, weight: .medium))
                    .foregroundStyle(AppDesign.titleColor)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Toggle("", isOn: $isOn)
                .tint(AppDesign.accent)
                .labelsHidden()
        }
        .padding(14)
    }
}

// MARK: - Step 4 : Informations personnelles (employeur + titulaire)

private struct OBProfileOwnerView: View {
    @Binding var draft: OBProfileDraft
    let index: Int
    let total: Int
    let isLastProfile: Bool
    let onNext: () -> Void

    var body: some View {
        OBStepLayout(
            icon: "person.text.rectangle.fill",
            iconColor: AppDesign.settingsBlue,
            title: "Informations personnelles",
            subtitle: "Ces donn\u{00E9}es am\u{00E9}liorent la d\u{00E9}tection automatique des revenus.",
            profileIndex: index,
            profileTotal: total,
            ctaLabel: isLastProfile ? "Terminer la configuration" : "Profil suivant",
            onNext: onNext
        ) {
            VStack(spacing: 16) {
                OBTextFieldCard(
                    icon: "building.2.fill",
                    iconColor: AppDesign.settingsTeal,
                    title: "Nom de l\u{2019}employeur",
                    placeholder: "Ex\u{00A0}: Acme Conseil, SNCF\u{2026}",
                    hint: "D\u{00E9}tecte automatiquement votre salaire entrant.",
                    text: $draft.employerKeyword
                )

                OBTextFieldCard(
                    icon: "person.fill",
                    iconColor: AppDesign.settingsMauve,
                    title: "Nom du titulaire",
                    placeholder: "Ex\u{00A0}: Jean Dupont",
                    hint: "D\u{00E9}tecte les virements depuis votre Livret\u{00A0}A.",
                    text: $draft.ownerName
                )

                Text("Ces champs sont optionnels. Vous pouvez les modifier \u{00E0} tout moment dans les r\u{00E9}glages.")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 4)
            }
        }
    }
}

private struct OBTextFieldCard: View {
    let icon: String
    let iconColor: Color
    let title: String
    let placeholder: String
    let hint: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius)
                        .fill(iconColor.opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(iconColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(AppDesign.titleColor)
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }

            TextField(placeholder, text: $text)
                .font(.body)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(AppDesign.background)
                .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
        }
        .padding(14)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
    }
}

// MARK: - UIKit Document Picker (onboarding)

private struct OBDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onCancel: onCancel) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = [.json, .plainText, .data, .item]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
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
