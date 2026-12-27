import SwiftUI
import SwiftData

/// Vue listant toutes les transactions marquées "Exclure des totaux" (isHidden = true).
/// Accessible depuis Paramètres → Outils & Données → Transactions masquées.
struct HiddenTransactionsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(
        filter: #Predicate<Transaction> { $0.isHidden == true },
        sort: \Transaction.date,
        order: .reverse
    ) private var hiddenTransactions: [Transaction]

    @State private var transactionToEdit: Transaction?

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    var body: some View {
        Group {
            if hiddenTransactions.isEmpty {
                ContentUnavailableView(
                    "Aucune transaction masquée",
                    systemImage: "eye.slash",
                    description: Text("Les transactions exclues des totaux apparaissent ici.")
                )
            } else {
                List {
                    Section {
                        ForEach(hiddenTransactions) { transaction in
                            Button {
                                transactionToEdit = transaction
                            } label: {
                                HStack(spacing: 12) {
                                    // Icône catégorie
                                    ZStack {
                                        RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius)
                                            .fill(AppDesign.captionColor.opacity(0.12))
                                            .frame(width: AppDesign.iconBackgroundSize,
                                                   height: AppDesign.iconBackgroundSize)
                                        Image(systemName: transaction.category?.icon ?? "creditcard")
                                            .font(.system(size: AppTypography.iconSizeSmall))
                                            .foregroundStyle(AppDesign.captionColor)
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(transaction.displayTitle)
                                            .font(AppTypography.rowTitle)
                                            .fontWeight(.medium)
                                            .foregroundStyle(AppDesign.titleColor.opacity(0.6))
                                            .lineLimit(1)
                                        Text(Self.dateFormatter.string(from: transaction.date))
                                            .font(AppTypography.rowSubtitle)
                                            .foregroundStyle(AppDesign.captionColor)
                                    }

                                    Spacer()

                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(transaction.amount.currencyFormatted)
                                            .font(AppTypography.rowTitle)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(AppDesign.captionColor)
                                        Image(systemName: "eye.slash")
                                            .font(.caption2)
                                            .foregroundStyle(AppDesign.captionColor.opacity(0.5))
                                    }

                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppDesign.captionColor.opacity(0.3))
                                }
                                .padding(.vertical, 2)
                                .opacity(0.7)
                            }
                            .buttonStyle(.plain)
                            .appRowBackground()
                        }
                    } header: {
                        Text("\(hiddenTransactions.count) transaction\(hiddenTransactions.count > 1 ? "s" : "") masquée\(hiddenTransactions.count > 1 ? "s" : "")")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                            .textCase(nil)
                    } footer: {
                        Text("Elles restent visibles dans les listes (accueil, Analyse, comptes…) mais ne comptent pas dans les totaux et graphiques. Ouvrez-en une pour décocher « Exclure des totaux ».")
                    }
                }
                .appListStyle()
                .scrollContentBackground(.hidden)
            }
        }
        .background(AppDesign.background)
        .navigationTitle("Transactions masquées")
        .appPageHeader()
        .sheet(item: $transactionToEdit) { transaction in
            AddTransactionView(transaction: transaction)
        }
    }
}
