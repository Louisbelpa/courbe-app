import SwiftUI
import SwiftData

struct AddTransactionView: View {
    private struct SplitDraft: Identifiable {
        let id: UUID
        var category: Category?
        var amountText: String
    }
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    // Mode édition
    var transaction: Transaction?

    @State private var amount: String = ""
    @State private var date: Date = .now
    @State private var note: String = ""
    @State private var merchant: String = ""
    @State private var originalMerchant: String = ""
    @State private var originalNote: String = ""
    @State private var prettyOriginalMerchant: String = ""
    @State private var prettyOriginalNote: String = ""
    // On ne "restaure" les valeurs brutes (avec "\" potentiels) que quand on n'a
    // pas fait de split "merchant · note" pour préparer le champ d'affichage.
    @State private var shouldPreserveOriginalForSave: Bool = false
    @State private var type: TransactionType
    @State private var selectedCategory: Category? = nil
    @State private var selectedIncomeSource: IncomeSource = .salary
    @State private var isRecurrent: Bool = false
    @State private var recurrenceFrequency: RecurrenceFrequency = .monthly
    /// Remboursement récurrent dont le montant change chaque mois (ex. part de loyer + dépenses partagées).
    @State private var isVariableRefund: Bool = false
    @State private var showAmountError = false
    @State private var isHidden: Bool = false
    @State private var isSplitEnabled: Bool = false
    @State private var splitRows: [SplitDraft] = []
    @State private var splitErrorMessage: String?

    init(defaultType: TransactionType = .expense, transaction: Transaction? = nil) {
        self.transaction = transaction
        _type = State(initialValue: transaction?.type ?? defaultType)
        _selectedIncomeSource = State(initialValue: transaction?.incomeSource ?? .salary)
        _isRecurrent = State(initialValue: transaction?.isRecurrent ?? false)
        _recurrenceFrequency = State(initialValue: transaction?.recurrenceFrequency ?? .monthly)
        _isVariableRefund = State(initialValue: transaction.map { VariableRefundStore.isVariable($0) } ?? false)
        _isHidden = State(initialValue: transaction?.isHidden ?? false)
    }

    private var isEditing: Bool { transaction != nil }

    /// Dépenses et remboursements peuvent être récurrents (les remboursements sont suivis comme « attendus »).
    private var canBeRecurrent: Bool {
        type == .expense || selectedIncomeSource == .refund
    }

    private var title: String {
        isEditing ? "Modifier" : (type == .expense ? "Nouvelle dépense" : "Nouveau revenu")
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    // Sélecteur type
                    if !isEditing {
                        Section {
                            Picker("Type", selection: $type) {
                                ForEach(TransactionType.allCases, id: \.self) { t in
                                    Text(t.label).tag(t)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    }

                    // Montant
                    Section("Montant") {
                        HStack {
                            TextField("0,00", text: $amount)
                                .keyboardType(.decimalPad)
                                .font(CurveDesign.isActive ? AppTypography.fontAmountLarge : AppTypography.fontAmountMedium)
                                .foregroundStyle(type == .expense ? AppDesign.titleColor : AppDesign.emerald)
                            Text("€")
                                .font(.title2)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                        .padding(.vertical, 4)
                        if showAmountError {
                            Text("Veuillez entrer un montant valide")
                                .font(.caption)
                                .foregroundStyle(AppDesign.rose)
                        }
                    }

                    // Détails
                    Section("Détails") {
                        DatePicker("Date", selection: $date, displayedComponents: .date)

                        TextField("Marchand", text: $merchant)
                            .textContentType(.organizationName)

                        TextField("Note", text: $note)
                            .textContentType(.none)
                    }

                    // Exclure des totaux
                    Section {
                        Toggle("Exclure des totaux", isOn: $isHidden)
                    }

                    // Catégorie / Source
                    if type == .expense {
                        Section("Récurrence") {
                            Toggle("Dépense récurrente", isOn: $isRecurrent)
                            if isRecurrent {
                                Picker("Fréquence", selection: $recurrenceFrequency) {
                                    ForEach(RecurrenceFrequency.allCases, id: \.self) { freq in
                                        Label(freq.label, systemImage: freq.icon)
                                            .tag(freq)
                                    }
                                }
                                .pickerStyle(.menu)
                            }
                        }

                        Section("Catégorie") {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
                                ForEach(categories) { cat in
                                    CategoryPickerCell(
                                        category: cat,
                                        isSelected: selectedCategory?.id == cat.id
                                    ) {
                                        selectedCategory = cat
                                    }
                                }
                            }
                            .padding(.vertical, 8)
                        }

                        Section("Ventilation (multi-catégories)") {
                            Toggle("Ventiler cette dépense", isOn: $isSplitEnabled)
                            if isSplitEnabled {
                                ForEach($splitRows) { $row in
                                    VStack(alignment: .leading, spacing: 8) {
                                        Picker("Catégorie", selection: $row.category) {
                                            Text("Sélectionner").tag(Category?.none)
                                            ForEach(categories) { cat in
                                                Text(cat.name).tag(Category?.some(cat))
                                            }
                                        }
                                        TextField("Montant", text: $row.amountText)
                                            .keyboardType(.decimalPad)
                                    }
                                }
                                .onDelete { offsets in
                                    splitRows.remove(atOffsets: offsets)
                                }
                                Button {
                                    splitRows.append(SplitDraft(id: UUID(), category: nil, amountText: ""))
                                } label: {
                                    Label("Ajouter une ligne", systemImage: "plus.circle.fill")
                                }
                                if let splitErrorMessage {
                                    Text(splitErrorMessage)
                                        .font(.caption)
                                        .foregroundStyle(AppDesign.rose)
                                }
                            }
                        }
                    } else {
                        Section("Source du revenu") {
                            ForEach(IncomeSource.allCases, id: \.self) { source in
                                Button {
                                    selectedIncomeSource = source
                                } label: {
                                    HStack {
                                        Image(systemName: source.icon)
                                            .foregroundStyle(AppDesign.accent)
                                            .frame(width: 28)
                                        Text(source.label)
                                            .foregroundStyle(AppDesign.titleColor)
                                        Spacer()
                                        if selectedIncomeSource == source {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(AppDesign.accent)
                                        }
                                    }
                                }
                            }
                        }

                        if selectedIncomeSource == .refund {
                            Section {
                                Toggle("Remboursement récurrent", isOn: $isRecurrent)
                                if isRecurrent {
                                    Picker("Fréquence", selection: $recurrenceFrequency) {
                                        ForEach(RecurrenceFrequency.allCases, id: \.self) { freq in
                                            Label(freq.label, systemImage: freq.icon)
                                                .tag(freq)
                                        }
                                    }
                                    .pickerStyle(.menu)
                                    Toggle("Montant variable", isOn: $isVariableRefund)
                                }
                            } header: {
                                Text("Récurrence")
                            } footer: {
                                Text(isRecurrent && isVariableRefund
                                     ? "Reconnu par l’émetteur quel que soit le montant. Montant attendu = moyenne des 3 derniers virements ; affiché en « remboursement attendu » tant qu’il n’est pas reçu."
                                     : "Un remboursement récurrent pas encore reçu sur la période est ajouté au solde après charges, comme s’il était déjà arrivé.")
                            }
                        }
                    }
                }.listRowBackground(AppDesign.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(AppDesign.background)
            .navigationTitle(title)
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { dismiss() }
                }
                AppToolbarItem(placement: .topBarTrailing) {
                    Button(isEditing ? "Enregistrer" : "Ajouter") {
                        save()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                guard let t = transaction else { return }
                let fmt = NumberFormatter()
                fmt.locale = Locale(identifier: "fr_FR")
                fmt.minimumFractionDigits = 0
                fmt.maximumFractionDigits = 2
                amount = fmt.string(from: NSNumber(value: t.amount)) ?? String(t.amount)
                date = t.date
                let rawMerchant = t.merchant
                let rawNote = t.note
                originalMerchant = rawMerchant
                originalNote = rawNote
                shouldPreserveOriginalForSave = false

                // Affichage : remplacer "\" (Boursorama) par des espaces.
                let m = rawMerchant
                    .replacingOccurrences(of: "\\", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let n = rawNote
                    .replacingOccurrences(of: "\\", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if m == n, !m.isEmpty, m.contains(" · ") {
                    let parts = m.split(separator: " · ", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                    merchant = parts.first ?? m
                    note = parts.count > 1 ? parts[1] : ""
                } else if m.isEmpty, n.contains(" · ") {
                    let parts = n.split(separator: " · ", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                    merchant = parts.first ?? ""
                    note = parts.count > 1 ? parts[1] : ""
                } else {
                    merchant = m
                    note = n
                    shouldPreserveOriginalForSave = true
                }
                prettyOriginalMerchant = merchant
                prettyOriginalNote = note
                selectedCategory = t.category
                selectedIncomeSource = t.incomeSource ?? .salary
                isRecurrent = t.isRecurrent
                recurrenceFrequency = t.recurrenceFrequency ?? .monthly
                isHidden = t.isHidden
                let existingSplits = t.splitItems
                isSplitEnabled = !existingSplits.isEmpty
                splitRows = existingSplits.map { split in
                    SplitDraft(
                        id: split.id,
                        category: split.category,
                        amountText: Self.amountToText(split.amount)
                    )
                }
                if isSplitEnabled, splitRows.isEmpty {
                    splitRows = [SplitDraft(id: UUID(), category: nil, amountText: "")]
                }
            }
        }
    }

    private func save() {
        let cleaned = amount.replacingOccurrences(of: ",", with: ".")
        guard let value = Double(cleaned), value > 0 else {
            showAmountError = true
            return
        }
        showAmountError = false
        splitErrorMessage = nil

        if let t = transaction {
            let merchantToSave: String
            let noteToSave: String
            if shouldPreserveOriginalForSave {
                merchantToSave = (merchant == prettyOriginalMerchant || prettyOriginalMerchant.isEmpty) ? originalMerchant : merchant
                noteToSave = (note == prettyOriginalNote || prettyOriginalNote.isEmpty) ? originalNote : note
            } else {
                // Cas "split" : on conserve la logique existante (merchant/note séparés à l'affichage).
                merchantToSave = merchant
                noteToSave = note
            }
            t.amount = value
            t.date = date
            t.note = noteToSave
            t.merchant = merchantToSave
            t.type = type
            t.category = (type == .expense && !isSplitEnabled) ? selectedCategory : nil
            t.incomeSource = type == .income ? selectedIncomeSource : nil
            t.isHidden = isHidden
            if type == .expense {
                guard applySplitsIfNeeded(to: t, totalAmount: value) else { return }
            } else {
                t.splitItems = []
            }
            if type == .expense {
                t.isRecurrent = isRecurrent
                t.recurrenceFrequency = isRecurrent ? recurrenceFrequency : nil
                // Règle auto : certains mots-clés forcent une récurrence mensuelle (ex. LIGUE 1, NETFLIX…).
                _ = t.applyForcedMonthlyRecurringIfNeeded()
            } else if selectedIncomeSource == .refund {
                t.isRecurrent = isRecurrent
                t.recurrenceFrequency = isRecurrent ? recurrenceFrequency : nil
                if isRecurrent {
                    VariableRefundStore.setVariable(isVariableRefund, for: t)
                }
            }
            modelContext.safeSave()
            applyCategoryToSameMerchant(merchant: merchantToSave, category: selectedCategory)
        } else {
            let newTransaction = Transaction(
                amount: value,
                date: date,
                note: note,
                type: type,
                incomeSource: type == .income ? selectedIncomeSource : nil,
                merchant: merchant,
                isRecurrent: canBeRecurrent && isRecurrent,
                recurrenceFrequency: (canBeRecurrent && isRecurrent) ? recurrenceFrequency : nil,
                category: (type == .expense && !isSplitEnabled) ? selectedCategory : nil,
                isHidden: isHidden
            )
            if type == .expense {
                guard applySplitsIfNeeded(to: newTransaction, totalAmount: value) else { return }
            }
            _ = newTransaction.applyForcedMonthlyRecurringIfNeeded()
            if newTransaction.isRecurringRefund {
                VariableRefundStore.setVariable(isVariableRefund, for: newTransaction)
            }
            modelContext.insert(newTransaction)
            modelContext.safeSave()
            applyCategoryToSameMerchant(merchant: merchant, category: selectedCategory)
        }

        HapticService.transactionSaved()
        AppEventBus.shared.emitTransactionsChanged()
        dismiss()
    }

    /// Applique la catégorie choisie à toutes les dépenses ayant le même libellé (marchand).
    private func applyCategoryToSameMerchant(merchant: String, category: Category?) {
        guard type == .expense, let cat = category else { return }
        if isSplitEnabled { return }
        let m = merchant
            .replacingOccurrences(of: "\\", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !m.isEmpty else { return }
        let descriptor = FetchDescriptor<Transaction>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        let all = (try? modelContext.fetch(descriptor)) ?? []
        let sameMerchant = all.filter { tx in
            tx.type == .expense
            && tx.merchant
                .replacingOccurrences(of: "\\", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines) == m
        }
        for t in sameMerchant {
            t.category = cat
        }
        modelContext.safeSave()
    }

    private func applySplitsIfNeeded(to transaction: Transaction, totalAmount: Double) -> Bool {
        guard isSplitEnabled else {
            transaction.splitItems = []
            return true
        }
        let parsedRows: [(Category, Double)] = splitRows.compactMap { row in
            guard let cat = row.category else { return nil }
            let cleaned = row.amountText.replacingOccurrences(of: ",", with: ".")
            guard let amount = Double(cleaned), amount > 0 else { return nil }
            return (cat, amount)
        }
        guard !parsedRows.isEmpty else {
            splitErrorMessage = "Ajoute au moins une ligne valide."
            return false
        }
        let splitSum = parsedRows.reduce(0) { $0 + $1.1 }
        guard abs(splitSum - totalAmount) <= 0.01 else {
            splitErrorMessage = "La somme des lignes doit egaler le montant total."
            return false
        }
        transaction.splitItems = parsedRows.map { cat, amount in
            TransactionSplit(amount: amount, category: cat, transaction: transaction)
        }
        return true
    }

    private static func amountToText(_ amount: Double) -> String {
        let fmt = NumberFormatter()
        fmt.locale = Locale(identifier: "fr_FR")
        fmt.minimumFractionDigits = 0
        fmt.maximumFractionDigits = 2
        return fmt.string(from: NSNumber(value: amount)) ?? "\(amount)"
    }
}

// MARK: - Cellule de sélection de catégorie
struct CategoryPickerCell: View {
    let category: Category
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(isSelected ? category.color : category.color.opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: category.icon)
                        .foregroundStyle(isSelected ? AppDesign.cardBackground : category.color)
                        .font(.system(size: 18))
                }
                Text(category.name)
                    .font(.caption2)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? category.color : AppDesign.captionColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                    .fill(isSelected ? category.color.opacity(0.1) : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                            .strokeBorder(isSelected ? category.color : .clear, lineWidth: 1.5)
                    )
            )
        }
        .buttonStyle(.plain)
    }
}
