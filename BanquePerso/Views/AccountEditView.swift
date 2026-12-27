import SwiftUI
import SwiftData

/// Vue de modification d'un compte : renommer, couleur d'icône, et affichage dans « Mon épargne ».
struct AccountEditView: View {
    @Bindable var account: Account
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isNameFocused: Bool

    @State private var selectedColor: Color = Color(hex: "#6B8AA3")!
    @State private var showDeleteAccountConfirmation = false
    /// Saisie du solde pour les comptes manuels (ex. Livret A) ; synchronisé avec account.balance à l’apparition et à la sauvegarde.
    @State private var editableBalance: String = ""

    private var isManualAccount: Bool { (account.finaryAccountId ?? "").isEmpty }

    private let presetColors: [Color] = [
        Color(hex: "#6B8AA3")!, Color(hex: "#5B9A8B")!, Color(hex: "#2D6A4F")!,
        Color(hex: "#81B29A")!, Color(hex: "#E07A5F")!, Color(hex: "#A78BBA")!,
        Color(hex: "#D4A373")!, Color(hex: "#C1846B")!, Color(hex: "#7CAFA4")!,
        Color(hex: "#D4C27A")!, Color(hex: "#9C7DB8")!, Color(hex: "#9CA3AF")!,
    ]

    var body: some View {
        Form {
            Group {
                Section {
                    TextField("Nom du compte", text: $account.name)
                        .focused($isNameFocused)
                        .onSubmit { save() }
                } header: {
                    Text("Nom")
                }

                Section {
                    // Aperçu de l'icône avec la couleur choisie
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(selectedColor.opacity(0.15))
                                .frame(width: 44, height: 44)
                            Image(systemName: account.iconName)
                                .font(.system(size: 18))
                                .foregroundStyle(selectedColor)
                        }
                        Text(account.name.isEmpty ? "Nom du compte" : account.name)
                            .foregroundStyle(account.name.isEmpty ? AppDesign.captionColor : AppDesign.titleColor)
                    }
                    .padding(.vertical, 4)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(presetColors, id: \.self) { color in
                            Circle()
                                .fill(color)
                                .frame(width: 36, height: 36)
                                .overlay(
                                    Circle()
                                        .strokeBorder(.white, lineWidth: 3)
                                        .opacity(selectedColor == color ? 1 : 0)
                                )
                                .shadow(color: color.opacity(0.4), radius: 4)
                                .onTapGesture {
                                    selectedColor = color
                                    account.colorHex = color.hexString
                                    save()
                                }
                        }
                    }
                    .padding(.vertical, 8)
                } header: {
                    Text("Couleur de l'icône")
                }

                Section {
                    Toggle(isOn: $account.showInEpargneSection) {
                        Label("Afficher dans Mon épargne", systemImage: "banknote.fill")
                    }
                    .onChange(of: account.showInEpargneSection) { _, _ in save() }

                    Toggle(isOn: $account.isHidden) {
                        Label("Masquer ce compte", systemImage: "eye.slash")
                    }
                    .tint(AppDesign.orange)
                    .onChange(of: account.isHidden) { _, _ in save() }
                } header: {
                    Text("Affichage sur l'accueil")
                } footer: {
                    Text("« Masquer » retire le compte de l'accueil et des totaux sans le supprimer.")
                }

                Section {
                    if isManualAccount {
                        HStack {
                            Text("Solde")
                            TextField("0", text: $editableBalance)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .onSubmit { saveBalanceIfNeeded() }
                            Text("€")
                        }
                    } else {
                        HStack {
                            Text("Solde")
                            Spacer()
                            Text(account.balance.currencyFormatted)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                } header: {
                    Text("Solde actuel")
                } footer: {
                    if isManualAccount {
                        Text("Les virements vers ce compte datant d’avant la date de saisie n’impactent pas ce solde.")
                    } else {
                        Text("Mis à jour via Finary ou import CSV. Ouvrez un compte pour voir le détail des mouvements.")
                    }
                }

                if isManualAccount {
                    Section {
                        Button(role: .destructive) {
                            showDeleteAccountConfirmation = true
                        } label: {
                            Label("Supprimer ce compte", systemImage: "trash")
                        }
                    } header: {
                        Text("Zone de danger")
                    } footer: {
                        Text("Les transactions liées à ce compte ne seront pas supprimées mais n’auront plus de compte associé.")
                    }
                }
            }.listRowBackground(AppDesign.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Modifier le compte")
        .appPageHeader()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("OK") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
            }
        }
        .onAppear {
            selectedColor = account.color
            let currentBalance: Double = {
                if isManualAccount && account.isSavings {
                    return EnableBankingService.computedBalanceForManualLivret(account: account, modelContext: modelContext)
                }
                return account.balance
            }()
            editableBalance = formatBalanceForEdit(currentBalance)
        }
        .onDisappear { save() }
        .alert("Supprimer ce compte ?", isPresented: $showDeleteAccountConfirmation) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) {
                modelContext.delete(account)
                modelContext.safeSave()
                dismiss()
            }
        } message: {
            Text("« \(account.name) » sera supprimé. Les transactions restent en base sans compte associé.")
        }
    }

    private func formatBalanceForEdit(_ value: Double) -> String {
        if value == 0 { return "" }
        let formatter = NumberFormatter()
        formatter.decimalSeparator = ","
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private func saveBalanceIfNeeded() {
        guard isManualAccount else { return }
        let trimmed = editableBalance.replacingOccurrences(of: ",", with: ".")
        guard let value = Double(trimmed) else { return }
        let previous = account.balance
        account.balance = value
        account.manualBalanceAsOfDate = Date()
        modelContext.safeSave()
        if abs(value - previous) > 0.01 {
            AppEventBus.shared.emitTransactionsChanged()
        }
    }

    private func save() {
        account.iconName = Account.iconFor(name: account.name, isSavings: account.isSavings)
        var balanceDidChange = false
        if isManualAccount {
            let trimmed = editableBalance.replacingOccurrences(of: ",", with: ".")
            if let value = Double(trimmed) {
                let currentBalance: Double = {
                    if account.isSavings {
                        return EnableBankingService.computedBalanceForManualLivret(account: account, modelContext: modelContext)
                    }
                    return account.balance
                }()
                // On ne met à jour la date de référence que si le solde saisi est différent du solde actuel calculé
                if abs(value - currentBalance) > 0.01 {
                    account.balance = value
                    account.manualBalanceAsOfDate = Date()
                    balanceDidChange = true
                }
            }
        }
        modelContext.safeSave()
        // Notifier le Dashboard pour qu'il recharge derived.currentAccountBalance
        // immédiatement — sans attendre le prochain pull-to-refresh ou cold launch.
        // Critique : sans cette notification, account.balance modifié en mémoire
        // n'est reflété dans projectedBalance/displayBalance qu'après le P2R.
        if balanceDidChange {
            AppEventBus.shared.emitTransactionsChanged()
        }
    }
}
