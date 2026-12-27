import SwiftUI

/// Compte joint : ce que chacun a versé, et qui doit combien à l'autre.
struct SharedAccountView: View {
    let profile: UserProfile

    @Environment(ProfileManager.self) private var profileManager
    @Environment(ProfilePreferences.self) private var prefs
    @State private var config = SharedAccountConfig()
    @State private var hasLoadedConfig = false
    @State private var deposits: [SharedDeposit]?
    @State private var range: Span = .current

    private enum Span: Int, CaseIterable, Identifiable {
        case current = 1, quarter = 3, year = 12
        var id: Int { rawValue }
        var label: String {
            switch self {
            case .current: return "Ce mois"
            case .quarter: return "3 mois"
            case .year: return "12 mois"
            }
        }
    }

    private var maskAmounts: Bool { prefs.maskAmounts }

    var body: some View {
        List {
            Group {
                peopleSection
                if config.isReady {
                    resultSection
                    depositsSection
                }
            }
            .appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Partage du compte")
        .appPageHeader()
        .toolbarVisibility(.visible, for: .navigationBar)
        .onAppear {
            guard !hasLoadedConfig else { return }
            config = SharedAccountConfig.load(profileId: profile.id)
            hasLoadedConfig = true
        }
        .onChange(of: config) { _, new in
            if hasLoadedConfig { new.save(profileId: profile.id) }
        }
        .task(id: range) {
            let loaded = await SharedDeposit.load(container: profileManager.containerFor(profile), since: rangeStart)
            if !Task.isCancelled { deposits = loaded }
        }
    }

    /// Bornes de salaire, comme l'accueil : « ce mois » = période en cours.
    private var rangeStart: Date {
        let starts = SalaryDetection.monthPeriodStartDates(
            from: profileManager.containerFor(profileManager.salaryPeriodDetectionProfile(for: profile)).mainContext,
            salaryDay: profileManager.effectiveSalaryDay(for: profile),
            defaultsProfileId: profileManager.salaryPeriodSourceProfileId(for: profile)
        )
        if starts.count >= range.rawValue { return starts[range.rawValue - 1] }
        return starts.last ?? Date().startOfMonth
    }

    private var peopleSection: some View {
        Section {
            TextField("Nom de la première personne", text: $config.firstName)
                .textContentType(.name)
            TextField("Nom de la seconde personne", text: $config.secondName)
                .textContentType(.name)
            if config.isReady {
                Stepper(value: $config.firstPercent, in: 5...95, step: 5) {
                    Text("\(config.firstName) \(config.firstPercent) % · \(config.secondName) \(100 - config.firstPercent) %")
                        .font(AppTypography.rowTitle)
                }
            }
        } header: {
            settingsSectionHeader("Qui partage ce compte ?")
        } footer: {
            Text("Écris les noms comme sur les virements reçus : ils sont attribués tout seuls.")
        }
    }

    private var resultSection: some View {
        let settlement = SharedSettlement(deposits: deposits ?? [], config: config)
        return Section {
            Picker("Période", selection: $range) {
                ForEach(Span.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            amountRow("\(config.firstName) a versé", settlement.firstTotal)
            amountRow("\(config.secondName) a versé", settlement.secondTotal)
            VStack(alignment: .leading, spacing: 4) {
                if settlement.isBalanced {
                    Text("Vous êtes à l'équilibre")
                        .font(.headline)
                        .foregroundStyle(AppDesign.emerald)
                } else {
                    let isSecondDebtor = settlement.secondOwesFirst > 0
                    Text("\(isSecondDebtor ? config.secondName : config.firstName) doit à \(isSecondDebtor ? config.firstName : config.secondName)")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                    Text(abs(settlement.secondOwesFirst).currencyFormatted)
                        .font(AppTypography.fontAmountMedium)
                        .foregroundStyle(AppDesign.titleColor)
                        .blur(radius: maskAmounts ? 12 : 0)
                }
            }
            .padding(.vertical, 6)
        } header: {
            settingsSectionHeader("Qui doit combien")
        } footer: {
            Text("À régler directement entre vous. Un virement fait vers le compte joint compterait comme un nouveau versement.")
        }
    }

    private func amountRow(_ title: String, _ amount: Double) -> some View {
        HStack {
            Text(title).font(AppTypography.rowTitle)
            Spacer()
            Text(amount.currencyFormatted)
                .font(.subheadline.weight(.semibold))
                .blur(radius: maskAmounts ? 8 : 0)
        }
        .foregroundStyle(AppDesign.titleColor)
    }

    private var depositsSection: some View {
        Section {
            if let deposits {
                if deposits.isEmpty {
                    Text("Aucun versement sur cette période.")
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
                ForEach(deposits) { depositRow($0) }
            } else {
                ProgressView()
            }
        } header: {
            settingsSectionHeader("Versements reçus")
        } footer: {
            Text("Un versement « à attribuer » n'est pas compté. Ton choix est retenu pour les suivants du même nom.")
        }
    }

    private func depositRow(_ deposit: SharedDeposit) -> some View {
        let owner = config.owner(ofLabel: deposit.label)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(deposit.name)
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(1)
                Text("\(deposit.total.currencyFormatted) · \(deposit.count) versement(s)")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .blur(radius: maskAmounts ? 6 : 0)
            }
            Spacer()
            Menu {
                Button(config.firstName) { config.assignments[deposit.label] = .first }
                Button(config.secondName) { config.assignments[deposit.label] = .second }
                Button("Ne pas compter") { config.assignments[deposit.label] = .ignored }
            } label: {
                Text(ownerLabel(owner))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(owner == nil ? AppDesign.orange : AppDesign.accent)
            }
        }
    }

    private func ownerLabel(_ owner: SharedAccountConfig.Owner?) -> String {
        switch owner {
        case .first: return config.firstName
        case .second: return config.secondName
        case .ignored: return "Non compté"
        case nil: return "À attribuer"
        }
    }
}
