import SwiftUI
import SwiftData

// MARK: - Helper récurrence (dédupliqué)

extension Transaction {
    func isForceRecurrentDisplay(recurringChargeKeys: Set<String>) -> Bool {
        recurringChargeKeys.contains(Transaction.recurringDisplayKey(for: self))
        || self.looksLikeForcedMonthlyRecurring
    }
}

// MARK: - Ligne transaction (style Bankin' : catégorie + libellé + date courte)

struct TransactionRowView: View {
    let transaction: Transaction
    var displayAsCredit: Bool = false
    var signedAmountForLivret: Double? = nil
    var titlePrefix: String? = nil
    var forceRecurrentDisplay: Bool = false
    /// Utilisé dans "Transactions à venir" pour éviter d'afficher une date pas fiable côté OTHR.
    var hideDate: Bool = false
    /// Ouvre la fiche depuis l'écran parent. À fournir dans les longues listes : sinon chaque ligne porte sa propre feuille,
    /// ce qui alourdit le défilement.
    var onEdit: (() -> Void)? = nil
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }
    @State private var showEditSheet = false

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "d MMM"
        return f
    }()

    private var isRecurrentForDisplay: Bool {
        transaction.isRecurrent || transaction.recurrenceFrequency != nil || forceRecurrentDisplay
    }

    var body: some View {
        if onEdit != nil {
            rowContent
        } else {
            rowContent.sheet(isPresented: $showEditSheet) {
                AddTransactionView(transaction: transaction)
            }
        }
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius)
                        .fill(iconColor.opacity(0.10))
                        .frame(width: AppDesign.iconBackgroundSize, height: AppDesign.iconBackgroundSize)
                    Image(systemName: iconName)
                        .foregroundStyle(iconColor)
                        .font(.system(size: AppTypography.iconSizeSmall, weight: .medium))
                }
                if isRecurrentForDisplay {
                    ZStack {
                        Circle()
                            .fill(AppDesign.cardBackground)
                            .frame(width: 16, height: 16)
                        Image(systemName: "repeat")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(AppDesign.orange)
                    }
                    .offset(x: 4, y: 4)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text((titlePrefix ?? "") + transaction.listDisplayTitle)
                    .font(AppTypography.rowTitle)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .foregroundStyle(AppDesign.titleColor)

                HStack(spacing: 4) {
                    Text(categoryOrSourceLabel)
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                    if isRecurrentForDisplay {
                        let forcedFreq: RecurrenceFrequency? = forceRecurrentDisplay ? .monthly : nil
                        let freq = transaction.recurrenceFrequency ?? RecurrenceFrequency(rawValue: transaction.recurrenceFrequencyRaw ?? "") ?? forcedFreq
                        if let freq {
                        Text(freq.label)
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(AppDesign.orange.opacity(0.10))
                            .foregroundStyle(AppDesign.orange)
                            .clipShape(Capsule())
                        }
                    }
                    if transaction.isHidden {
                        Image(systemName: "eye.slash")
                            .font(.caption2)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(amountText)
                    .font(AppTypography.rowAmount)
                    .fontWeight(.semibold)
                    .foregroundStyle(amountColor)
                    .blur(radius: maskAmounts ? 6 : 0)
                Text(hideDate ? "" : Self.shortDateFormatter.string(from: transaction.date))
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
            }
        }
        }
        .contextMenu {
            Button("Modifier", systemImage: "pencil") {
                HapticService.lightTap()
                if let onEdit { onEdit() } else { showEditSheet = true }
            }
            Divider()
            Button(transaction.isHidden ? "Afficher" : "Masquer",
                   systemImage: transaction.isHidden ? "eye" : "eye.slash") {
                HapticService.lightTap()
                transaction.isHidden.toggle()
                modelContext.safeSave()
            }
            Button("Supprimer", systemImage: "trash", role: .destructive) {
                HapticService.mediumTap()
                modelContext.delete(transaction)
                modelContext.safeSave()
            }
        }
    }

    private var amountText: String {
        if let signed = signedAmountForLivret {
            return (signed >= 0 ? "+" : "-") + abs(signed).currencyFormatted
        }
        if displayAsCredit {
            return "+\(transaction.amount.currencyFormatted)"
        }
        return transaction.type == .expense
            ? "-\(transaction.amount.currencyFormatted)"
            : "+\(transaction.amount.currencyFormatted)"
    }

    private var amountColor: Color {
        if let signed = signedAmountForLivret {
            return signed >= 0 ? AppDesign.income : AppDesign.titleColor
        }
        if displayAsCredit { return AppDesign.income }
        return transaction.type == .expense ? AppDesign.titleColor : AppDesign.income
    }

    private var categoryOrSourceLabel: String {
        if transaction.type == .income {
            return transaction.incomeSource?.label ?? "Revenu"
        }
        return transaction.category?.name ?? "Non catégorisé"
    }

    private var iconName: String {
        if transaction.type == .income {
            return transaction.incomeSource?.icon ?? "plus.circle"
        }
        return transaction.category?.icon ?? "creditcard"
    }

    private var iconColor: Color {
        if transaction.type == .income { return AppDesign.income }
        return transaction.category?.color ?? AppDesign.expense
    }
}

// MARK: - Feuille "Transactions à venir"

struct UpcomingTransactionsView: View {
    let transactions: [Transaction]
    var recurringChargeKeys: Set<String> = []
    /// Solde bancaire une fois ces opérations passées.
    var balanceAfter: Double?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var transactionToEdit: Transaction?
    /// Ids masqués localement via le swipe « Ignorer » : les retire de la liste sans attendre
    /// un rechargement du parent (la mutation `isHidden` persiste, elle, immédiatement).
    @State private var dismissedIds: Set<UUID> = []
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }

    private var visibleTransactions: [Transaction] {
        transactions.filter { !dismissedIds.contains($0.id) }
    }

    /// Tient compte des opérations ignorées ici, avant le rechargement de l'accueil.
    private var currentBalanceAfter: Double? {
        balanceAfter.map { balance in
            transactions.filter { dismissedIds.contains($0.id) }
                .reduce(balance) { $0 + ($1.type == .expense ? $1.amount : -$1.amount) }
        }
    }

    /// Masque (n'efface pas) une empreinte bancaire restée « à venir » : `isHidden = true` la retire
    /// du « à venir » et du solde projeté, reste réversible (menu → Afficher) et stable au re-sync.
    private func dismissUpcoming(_ transaction: Transaction) {
        HapticService.mediumTap()
        transaction.isHidden = true
        modelContext.safeSave(origin: "UpcomingTransactionsView.dismiss")
        withAnimation(AppMotion.easeShort) {
            _ = dismissedIds.insert(transaction.id)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    var body: some View {
        NavigationStack {
            Group {
                if visibleTransactions.isEmpty {
                    VStack(spacing: 12) {
                        ContentUnavailableView(
                            "Aucune transaction à venir",
                            systemImage: "calendar.badge.clock"
                        )
                    }
                    .padding(.horizontal, 8)
                } else {
                    List {
                        if let balance = currentBalanceAfter {
                            Section {
                                LabeledContent("Solde une fois passées") {
                                    Text(balance.currencyFormatted)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(balance < 0 ? AppDesign.brickRed : AppDesign.titleColor)
                                        .blur(radius: maskAmounts ? 12 : 0)
                                }
                                .font(.subheadline)
                                .appRowBackground()
                            }
                        }
                        Section {
                            ForEach(visibleTransactions) { transaction in
                                Button {
                                    transactionToEdit = transaction
                                } label: {
                                    HStack(spacing: 12) {
                                        let isRecurrent = transaction.isRecurrent || transaction.isForceRecurrentDisplay(recurringChargeKeys: recurringChargeKeys)

                                        TransactionRowView(
                                            transaction: transaction,
                                            forceRecurrentDisplay: isRecurrent,
                                            hideDate: (transaction.bankTransactionStatus ?? "").uppercased() == "OTHR"
                                        )
                                            .frame(maxWidth: .infinity, alignment: .leading)

                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(AppDesign.captionColor.opacity(0.4))
                                    }
                                    .padding(.vertical, 2)
                                }
                                .buttonStyle(.plain)
                                .appRowBackground()
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button {
                                        dismissUpcoming(transaction)
                                    } label: {
                                        Label("Ignorer", systemImage: "eye.slash")
                                    }
                                    .tint(.orange)
                                }
                            }
                        } footer: {
                            Text("Glisse une opération vers la gauche pour l'ignorer si elle ne sera pas débitée (ex. empreinte bancaire Uber, hôtel). Elle est retirée du solde à venir, sans être supprimée.")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                    .appListStyle()
                    .scrollContentBackground(.hidden)
                    .background(AppDesign.background)
                }
            }
            .navigationTitle("Transactions à venir")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                }
            }
            .sheet(item: $transactionToEdit) { t in
                AddTransactionView(transaction: t)
            }
        }
    }
}
