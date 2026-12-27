import SwiftUI
import SwiftData

struct OrganisationSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    @State private var salaryKeywordsText: String = ""
    @State private var isCleaningSalary = false
    @State private var showCleaningSuccess = false
    @State private var savingsOwnerName: String = ""

    var body: some View {
        List {
            Group {
            // MARK: - Cat\u{00E9}gories & R\u{00E8}gles
            Section {
                NavigationLink {
                    CategoriesView()
                } label: {
                    HStack {
                        settingIcon("tag.fill", color: AppDesign.settingsPurple)
                        Text("Cat\u{00E9}gories")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
                NavigationLink {
                    AutoRulesView()
                } label: {
                    HStack {
                        settingIcon("wand.and.stars", color: AppDesign.settingsWand)
                        Text("R\u{00E8}gles de cat\u{00E9}gorisation auto")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
            } header: {
                settingsSectionHeader("Organisation")
            } footer: {
                Text("Cat\u{00E9}gories et r\u{00E8}gles de classement \u{00E0} l\u{2019}import.")
                    .font(AppTypography.rowSubtitle)
            }

            // MARK: - Budget
            Section {
                NavigationLink {
                    BudgetOverviewView()
                } label: {
                    HStack {
                        settingIcon("chart.bar.fill", color: AppDesign.settingsGold)
                        Text("Suivi des budgets")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
            } header: {
                settingsSectionHeader("Budget")
            } footer: {
                Text("D\u{00E9}finissez un plafond par cat\u{00E9}gorie et suivez vos d\u{00E9}penses.")
                    .font(AppTypography.rowSubtitle)
            }

            // MARK: - Objectif d'épargne
            if profileManager.activeProfile.showEpargne {
                Section {
                    if let epargneCat = epargneCategory {
                        NavigationLink {
                            EditCategoryView(category: epargneCat, existingCount: categories.count)
                        } label: {
                            HStack {
                                settingIcon("target", color: epargneCategoryColor)
                                Text("Catégorie Épargne")
                                    .font(AppTypography.rowTitle)
                                    .foregroundStyle(AppDesign.titleColor)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            settingIcon("person.fill", color: AppDesign.settingsTeal)
                            Text("Nom du titulaire")
                                .font(AppTypography.rowTitle)
                                .foregroundStyle(AppDesign.titleColor)
                        }
                        TextField("Ex: Jean Dupont", text: $savingsOwnerName)
                            .font(.system(.caption, design: .monospaced))
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .onChange(of: savingsOwnerName) { _, newValue in
                                SavingsOwnerStore.setOwnerName(newValue.isEmpty ? nil : newValue, for: profileManager.activeProfile.id)
                            }
                    }
                    HStack {
                        if epargneCategory == nil {
                            settingIcon("target", color: epargneCategoryColor)
                        }
                        Picker("Objectif d'épargne", selection: savingsGoalBinding) {
                            Text("Désactivé").tag(0)
                            Text("10 % du salaire").tag(10)
                            Text("20 % du salaire").tag(20)
                            Text("30 % du salaire").tag(30)
                            Text("40 % du salaire").tag(40)
                            Text("50 % du salaire").tag(50)
                        }
                        .font(AppTypography.rowTitle)
                    }
                } header: {
                    settingsSectionHeader("Objectif d'épargne")
                } footer: {
                    Text("Nom utilisé pour détecter automatiquement les virements vers/depuis votre Livret A. Objectif mensuel basé sur les revenus.")
                        .font(AppTypography.rowSubtitle)
                }
            }

            // MARK: - D\u{00E9}tection salaire
            if profileManager.activeProfile.salaryPeriodAnchorProfileId == nil {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            settingIcon("banknote.fill", color: AppDesign.settingsTeal)
                            Text("Mots-cl\u{00E9}s employeur")
                                .font(AppTypography.rowTitle)
                                .foregroundStyle(AppDesign.titleColor)
                        }
                        HStack(spacing: 12) {
                            TextField("Ex: acme conseil, société générale", text: $salaryKeywordsText)
                                .font(.system(.caption, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .onChange(of: salaryKeywordsText) { _, newValue in
                                    let keywords = newValue
                                        .components(separatedBy: ",")
                                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                        .filter { !$0.isEmpty }
                                    SalaryDetection.customKeywords = keywords
                                    showCleaningSuccess = false
                                }
                                
                            Button {
                                isCleaningSalary = true
                                Task { @MainActor in
                                    SalaryDetection.applyRetroactiveSalaryDetection(context: modelContext)
                                    try? await Task.sleep(for: .seconds(0.3)) // slight delay for visual UX
                                    isCleaningSalary = false
                                    showCleaningSuccess = true
                                }
                            } label: {
                                if isCleaningSalary {
                                    ProgressView()
                                        .controlSize(.small)
                                        .padding(.horizontal, 16)
                                } else if showCleaningSuccess {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(AppDesign.emerald)
                                        .font(.title2)
                                        .padding(.horizontal, 10)
                                        .transition(.scale)
                                } else {
                                    Text("Nettoyer")
                                        .font(AppTypography.rowSubtitle)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(AppDesign.accentFill)
                                        .clipShape(Capsule())
                                }
                            }
                            .buttonStyle(.plain)
                            .animation(.default, value: isCleaningSalary)
                            .animation(.default, value: showCleaningSuccess)
                        }
                    }
                } header: {
                    settingsSectionHeader("D\u{00E9}tection salaire")
                } footer: {
                    Text("Mots-cl\u{00E9}s personnalis\u{00E9}s pour d\u{00E9}tecter votre salaire (s\u{00E9}par\u{00E9}s par des virgules). Les termes g\u{00E9}n\u{00E9}riques (salaire, paie, employeur\u{2026}) sont toujours actifs.")
                        .font(AppTypography.rowSubtitle)
                }
            }
            }
            .appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Organisation & Budget")
        .appPageHeader()
        .onAppear {
            salaryKeywordsText = SalaryDetection.customKeywords.joined(separator: ", ")
            savingsOwnerName = SavingsOwnerStore.ownerName(for: profileManager.activeProfile.id) ?? ""
        }
        .onDisappear {
            // Appliquer les règles de salaire rétroactivement à la fermeture
            // pour mettre à jour l'historique avec les nouveaux mots-clés.
            SalaryDetection.applyRetroactiveSalaryDetection(context: modelContext)
        }
    }

    // MARK: - Helpers

    private var epargneCategory: Category? {
        categories.first { $0.name.localizedCaseInsensitiveContains("pargne") }
    }

    private var epargneCategoryColor: Color {
        epargneCategory?.color ?? AppDesign.accent
    }
    
    private var savingsGoalBinding: Binding<Int> {
        Binding(
            get: { profileManager.activeProfile.savingsGoalPercent },
            set: { newValue in
                var p = profileManager.activeProfile
                p.savingsGoalPercent = newValue
                profileManager.updateProfile(p)
            }
        )
    }
}
