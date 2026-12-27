import SwiftUI

/// Cible de la feuille d'édition (`nil` = nouveau remboursement prévu).
struct PlannedRefundEditorTarget: Identifiable {
    let id = UUID()
    let refund: PlannedRefund?
}

/// Saisie d'un remboursement attendu sans transaction reçue (mutuelle, participation employeur…).
struct PlannedRefundEditorView: View {
    let existing: PlannedRefund?
    let onChange: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var label: String
    @State private var amountText: String
    @State private var frequency: RecurrenceFrequency
    @State private var isOneShot: Bool
    @State private var hasEndDate: Bool
    @State private var endDate: Date
    @State private var showDeleteConfirmation = false

    init(existing: PlannedRefund?, onChange: @escaping () -> Void) {
        self.existing = existing
        self.onChange = onChange
        _label = State(initialValue: existing?.label ?? "")
        _amountText = State(initialValue: existing.map { String(format: "%.2f", $0.amount).replacingOccurrences(of: ".", with: ",") } ?? "")
        _frequency = State(initialValue: existing?.frequency ?? .monthly)
        _isOneShot = State(initialValue: existing?.isOneShot ?? false)
        _hasEndDate = State(initialValue: existing?.endDate != nil)
        _endDate = State(initialValue: existing?.endDate
            ?? Calendar.current.date(byAdding: .month, value: 2, to: Date()) ?? Date())
    }

    private var parsedAmount: Double? {
        guard let value = Double(amountText.replacingOccurrences(of: ",", with: ".")), value > 0 else { return nil }
        return value
    }

    private var canSave: Bool {
        parsedAmount != nil && !label.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Montant") {
                    HStack {
                        TextField("0,00", text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(AppTypography.fontAmountMedium)
                            .foregroundStyle(AppDesign.emerald)
                        Text("€")
                            .font(.title2)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    TextField("Émetteur (ex. Mutuelle, Employeur)", text: $label)
                    Picker("Fréquence", selection: $isOneShot) {
                        Text("Une seule fois").tag(true)
                        Text("Récurrent").tag(false)
                    }
                    .pickerStyle(.segmented)
                    if !isOneShot {
                        Picker("Fréquence", selection: $frequency) {
                            ForEach(RecurrenceFrequency.allCases, id: \.self) { f in
                                Text(f.label).tag(f)
                            }
                        }
                        Toggle("Limité dans le temps", isOn: $hasEndDate)
                        if hasEndDate {
                            DatePicker("Dernière échéance", selection: $endDate, displayedComponents: .date)
                        }
                    }
                } footer: {
                    Text(isOneShot
                         ? "Ajouté au solde après charges jusqu’à sa réception, puis retiré automatiquement la période suivante."
                         : "Ajouté au solde après charges tant qu’il n’est pas reçu. Il passe en « reçu » dès qu’un virement avec un libellé proche arrive sur la période.")
                }

                if existing != nil {
                    Section {
                        Button("Supprimer ce remboursement", role: .destructive) {
                            showDeleteConfirmation = true
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "Remboursement attendu" : "Modifier")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                AppToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? "Ajouter" : "Enregistrer") { save() }
                        .disabled(!canSave)
                }
            }
            .alert("Supprimer ce remboursement attendu ?", isPresented: $showDeleteConfirmation) {
                Button("Annuler", role: .cancel) {}
                Button("Supprimer", role: .destructive) {
                    if let existing { PlannedRefundStore.remove(id: existing.id) }
                    onChange()
                    dismiss()
                }
            }
        }
    }

    private func save() {
        guard let amount = parsedAmount else { return }
        PlannedRefundStore.save(PlannedRefund(
            id: existing?.id ?? UUID(),
            label: label.trimmingCharacters(in: .whitespaces),
            amount: amount,
            frequency: frequency,
            isOneShot: isOneShot,
            endDate: !isOneShot && hasEndDate ? Calendar.current.startOfDay(for: endDate) : nil,
            createdAt: existing?.createdAt ?? Date()
        ))
        HapticService.mediumTap()
        onChange()
        dismiss()
    }
}
