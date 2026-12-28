import SwiftUI

struct ProfileEditorView: View {
    @Environment(ProfileManager.self) private var profileManager
    @Environment(\.dismiss) private var dismiss

    var editingProfile: UserProfile?

    @State private var name: String = ""
    @State private var selectedIcon: String = "person.fill"
    @State private var selectedColorHex: String = "#34C759"
    @State private var showBourse: Bool = true
    @State private var showEpargne: Bool = true
    @State private var showFinanceAssistant: Bool = true
    @State private var showProjetImmo: Bool = false
    @State private var savingsGoalPercent: Int = 0
    @State private var salaryPeriodAnchorProfileId: UUID?

    private var isEditing: Bool { editingProfile != nil }

    private var anchorableProfiles: [UserProfile] {
        profileManager.profiles.filter { p in
            guard let editing = editingProfile else { return true }
            return p.id != editing.id
        }
    }

    private static let availableIcons: [(label: String, icon: String)] = [
        ("Personne", "person.fill"),
        ("Groupe", "person.2.fill"),
        ("Maison", "house.fill"),
        ("Mallette", "briefcase.fill"),
        ("Carte", "creditcard.fill"),
        ("Cadeau", "gift.fill"),
        ("Panier", "cart.fill"),
        ("Immeuble", "building.2.fill"),
        ("Diplôme", "graduationcap.fill"),
        ("Coeur", "heart.fill"),
        ("Étoile", "star.fill"),
        ("Euro", "eurosign.circle.fill"),
    ]

    /// Pastels alignés sur les teintes des icônes des réglages (AppDesign / palette douce).
    private static let availableColors: [(label: String, hex: String)] = [
        ("Vert forêt", "#2D6A4F"),
        ("Vert sauge", "#81B29A"),
        ("Bleu ardoise", "#6B8AA3"),
        ("Terre cuite", "#E07A5F"),
        ("Sable", "#D4A373"),
        ("Mauve doux", "#A78BBA"),
        ("Ocre", "#D4C27A"),
        ("Framboise", "#C97B8B"),
        ("Bleu brume", "#5B9A8B"),
        ("Gris chaud", "#9CA3AF"),
    ]

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Nom") {
                        TextField("Nom du profil", text: $name)
                            .autocorrectionDisabled()
                    }

                    Section("Icône") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 6), spacing: 12) {
                            ForEach(Self.availableIcons, id: \.icon) { item in
                                let isSelected = selectedIcon == item.icon
                                Button {
                                    selectedIcon = item.icon
                                } label: {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius, style: .continuous)
                                            .fill(isSelected ? Color(hex: selectedColorHex)?.opacity(0.15) ?? Color.accentColor.opacity(0.15) : AppDesign.background)
                                            .frame(width: 48, height: 48)
                                        Image(systemName: item.icon)
                                            .font(.system(size: 20))
                                            .foregroundStyle(isSelected ? Color(hex: selectedColorHex) ?? .accentColor : .secondary)
                                    }
                                    .overlay {
                                        if isSelected {
                                            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius, style: .continuous)
                                                .stroke(Color(hex: selectedColorHex) ?? .accentColor, lineWidth: 2)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(item.label)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    Section("Couleur") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
                            ForEach(Self.availableColors, id: \.hex) { item in
                                let isSelected = selectedColorHex == item.hex
                                Button {
                                    selectedColorHex = item.hex
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(Color(hex: item.hex) ?? .gray)
                                            .frame(width: 40, height: 40)
                                        if isSelected {
                                            Circle()
                                                .stroke(.white, lineWidth: 3)
                                                .frame(width: 40, height: 40)
                                            Circle()
                                                .stroke(Color(hex: item.hex) ?? .gray, lineWidth: 2)
                                                .frame(width: 46, height: 46)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(item.label)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    Section {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius, style: .continuous)
                                    .fill(Color(hex: selectedColorHex) ?? .accentColor)
                                    .frame(width: 30, height: 30)
                                Image(systemName: selectedIcon)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.white)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name.isEmpty ? "Mon profil" : name)
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(AppDesign.titleColor)
                                Text("Aperçu du profil")
                                    .font(.caption)
                                    .foregroundStyle(AppDesign.captionColor)
                            }
                            Spacer()
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color(hex: selectedColorHex) ?? .accentColor)
                        }
                    } header: {
                        Text("Aperçu")
                    }

                    Section("Fonctionnalités") {
                        Toggle(isOn: $showBourse) {
                            Label("Bourse & Finary", systemImage: "chart.line.uptrend.xyaxis")
                        }
                        Toggle(isOn: $showEpargne) {
                            Label("Épargne", systemImage: "banknote")
                        }
                        Toggle(isOn: $showFinanceAssistant) {
                            Label("Assistant vocal", systemImage: "bubble.left.and.bubble.right.fill")
                        }
                        Toggle(isOn: $showProjetImmo) {
                            Label("Projet immo sur l'accueil", systemImage: "house.and.flag.fill")
                        }
                    }

                    if !anchorableProfiles.isEmpty {
                        Section {
                            Picker("Périodes (mois de salaire)", selection: $salaryPeriodAnchorProfileId) {
                                Text("Ce profil").tag(nil as UUID?)
                                ForEach(anchorableProfiles) { p in
                                    Text(p.name).tag(Optional(p.id))
                                }
                            }
                        } footer: {
                            Text("Utile pour un compte joint : les périodes suivent le jour de salaire du profil choisi.")
                        }
                    }

                }.listRowBackground(AppDesign.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .navigationTitle(isEditing ? "Modifier le profil" : "Nouveau profil")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                AppToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "Enregistrer" : "Créer") {
                        saveProfile()
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                if let p = editingProfile {
                    name = p.name
                    selectedIcon = p.icon
                    selectedColorHex = p.colorHex
                    showBourse = p.showBourse
                    showEpargne = p.showEpargne
                    showFinanceAssistant = p.showFinanceAssistant
                    showProjetImmo = p.showProjetImmo
                    savingsGoalPercent = p.savingsGoalPercent
                    salaryPeriodAnchorProfileId = p.salaryPeriodAnchorProfileId
                }
            }
        }
    }

    private func saveProfile() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        if var existing = editingProfile {
            existing.name = trimmedName
            existing.icon = selectedIcon
            existing.colorHex = selectedColorHex
            existing.showBourse = showBourse
            existing.showEpargne = showEpargne
            existing.showFinanceAssistant = showFinanceAssistant
            existing.showProjetImmo = showProjetImmo
            existing.savingsGoalPercent = savingsGoalPercent
            existing.salaryPeriodAnchorProfileId = salaryPeriodAnchorProfileId
            profileManager.updateProfile(existing)
        } else {
            let storeFilename = "profile_\(UUID().uuidString.prefix(8)).store"
            let profile = UserProfile(
                id: UUID(),
                name: trimmedName,
                icon: selectedIcon,
                colorHex: selectedColorHex,
                storeRelativePath: storeFilename,
                showBourse: showBourse,
                showEpargne: showEpargne,
                showFinanceAssistant: showFinanceAssistant,
                showProjetImmo: showProjetImmo,
                savingsGoalPercent: savingsGoalPercent,
                salaryPeriodAnchorProfileId: salaryPeriodAnchorProfileId
            )
            profileManager.addProfile(profile)
        }
    }
}
