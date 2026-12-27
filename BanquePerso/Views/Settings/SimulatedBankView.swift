import SwiftUI

/// Réglages › Banque simulée (préprod uniquement).
struct SimulatedBankView: View {
    @Environment(ProfileManager.self) private var profileManager

    @State private var runner = SimulatedBankRunner.shared
    @State private var isTestingAll = false
    @State private var setUpFailed = false

    private var testProfile: UserProfile? {
        profileManager.profiles.first { SimulatedBank.load(profileId: $0.id) != nil }
    }

    var body: some View {
        List {
            testAllSection
            if !runner.outcomes.isEmpty { outcomesSection }
            if let profile = testProfile, !isTestingAll {
                scenariosSection(profile)
                deleteSection(profile)
            }
        }
        .navigationTitle("Banque simulée")
        .appPageHeader()
        .alert("Test impossible", isPresented: $setUpFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("La banque simulée n'a pas pu être connectée. Réessaie.")
        }
    }

    // MARK: - Sections

    private var testAllSection: some View {
        Section {
            Button {
                testAll()
            } label: {
                HStack {
                    Text("Tout tester")
                        .fontWeight(.semibold)
                    Spacer()
                    if isTestingAll {
                        Text(runner.running?.title ?? "Préparation…")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                        ProgressView()
                    }
                }
            }
            .disabled(isTestingAll || runner.running != nil)
        } footer: {
            Text("Une fausse banque envoie des opérations inventées, et l'app vérifie ses propres montants. Environ une minute. Tes données ne sont pas touchées : tout se passe dans un profil « Banque test » à part.")
        }
        .appRowBackground()
    }

    private func scenariosSection(_ profile: UserProfile) -> some View {
        let bank = SimulatedBank.load(profileId: profile.id)
        return Section {
            ForEach(SimulatedBankRunner.Scenario.allCases) { scenario in
                Button {
                    HapticService.lightTap()
                    let context = profileManager.containerFor(profile).mainContext
                    Task {
                        await runner.run(scenario, profileId: profile.id, context: context, delaySeconds: scenario == .bigSync ? 5 : 0)
                    }
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(scenario.title)
                                .font(AppTypography.rowTitle)
                                .foregroundStyle(AppDesign.titleColor)
                            Text(scenario.subtitle)
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                        Spacer()
                        if runner.running == scenario { ProgressView() }
                    }
                }
                .disabled(isTestingAll || runner.running != nil || !(bank.map(scenario.isPossible) ?? false))
            }
        } header: {
            settingsSectionHeader("Un par un")
        } footer: {
            Text("Chaque bouton change la banque, puis rejoue un retour dans l'app et vérifie les montants de l'accueil. \(SimulatedBank.charges.count - (bank?.debitedCharges ?? 0)) charge(s) encore à débiter.")
        }
        .appRowBackground()
    }

    private var outcomesSection: some View {
        Section {
            ForEach(runner.outcomes) { outcome in
                VStack(alignment: .leading, spacing: 4) {
                    Label(outcome.scenario.title, systemImage: outcome.isOK ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(outcome.isOK ? AppDesign.emerald : AppDesign.rose)
                    Group {
                        amountLine("Solde", outcome.balance, isOK: outcome.isBalanceOK)
                        amountLine("Après charges", outcome.afterCharges, isOK: outcome.isAfterChargesOK)
                        if let expected = outcome.newBadges.expected {
                            Text("Pastille : +\(outcome.newBadges.shown)" + (outcome.areBadgesOK ? "" : " (attendu +\(expected))"))
                        }
                        Text("Synchro \(outcome.seconds.formatted(.number.precision(.fractionLength(1)))) s · plus long blocage \(outcome.longestFreezeMs) ms")
                    }
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
                }
            }
        } header: {
            settingsSectionHeader("Résultats")
        }
        .appRowBackground()
    }

    private func amountLine(_ name: String, _ amount: (shown: Double, expected: Double), isOK: Bool) -> some View {
        Text("\(name) : \(amount.shown.currencyFormatted)" + (isOK ? "" : " (attendu \(amount.expected.currencyFormatted))"))
    }

    private func deleteSection(_ profile: UserProfile) -> some View {
        Section {
            if profileManager.activeProfile.id != profile.id {
                Button("Voir le profil « \(profile.name) »") {
                    profileManager.switchTo(profile)
                }
            }
            Button("Supprimer le profil de test", role: .destructive) {
                profileManager.deleteProfile(profile)
                runner.clearOutcomes()
            }
        }
        .disabled(runner.running != nil)
        .appRowBackground()
    }

    // MARK: - Test complet

    /// Repart d'une banque neuve, puis enchaîne tous les scénarios.
    private func testAll() {
        HapticService.lightTap()
        isTestingAll = true
        Task { @MainActor in
            defer { isTestingAll = false }
            if let old = testProfile { profileManager.deleteProfile(old) }
            runner.clearOutcomes()
            let profile = UserProfile(
                id: UUID(),
                name: "Banque test",
                icon: "testtube.2",
                colorHex: "#FF9500",
                storeRelativePath: "profile_\(UUID().uuidString.prefix(8)).store",
                showBourse: false,
                showFinanceAssistant: false
            )
            profileManager.addProfile(profile)
            let context = profileManager.containerFor(profile).mainContext
            guard await runner.setUp(profileId: profile.id, context: context) else {
                profileManager.deleteProfile(profile)
                setUpFailed = true
                return
            }
            for scenario in SimulatedBankRunner.Scenario.allCases {
                await runner.run(scenario, profileId: profile.id, context: context)
            }
        }
    }
}
