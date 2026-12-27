import SwiftUI
import SwiftData

/// Point 7 — Vue de gestion des objectifs d'épargne par enveloppe.
struct SavingsGoalsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SavingsGoal.createdAt) private var goals: [SavingsGoal]
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }

    @State private var showAddSheet = false
    @State private var goalToEdit: SavingsGoal?

    var body: some View {
        List {
            Group {
                if goals.isEmpty {
                    emptyState
                } else {
                    // Résumé global
                    summarySection

                    // Objectifs en cours
                    let active = goals.filter { !$0.isCompleted }
                    if !active.isEmpty {
                        Section("En cours") {
                            ForEach(active) { goal in
                                goalRow(goal)
                                    .swipeActions(edge: .trailing) {
                                        Button(role: .destructive) {
                                            deleteGoal(goal)
                                        } label: {
                                            Label("Supprimer", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                    }

                    // Objectifs terminés
                    let completed = goals.filter { $0.isCompleted }
                    if !completed.isEmpty {
                        Section("Terminés ✓") {
                            ForEach(completed) { goal in
                                goalRow(goal)
                                    .swipeActions(edge: .trailing) {
                                        Button(role: .destructive) {
                                            deleteGoal(goal)
                                        } label: {
                                            Label("Supprimer", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                    }
                }
            }.appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Objectifs d'épargne")
        .appPageHeader()
        .toolbar {
            AppToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            AddSavingsGoalSheet()
        }
        .sheet(item: $goalToEdit) { goal in
            EditSavingsGoalSheet(goal: goal)
        }
    }

    // MARK: - Sections

    private var emptyState: some View {
        Section {
            VStack(spacing: 16) {
                Image(systemName: "target")
                    .font(.system(size: AppTypography.emptyStateIconSize))
                    .foregroundStyle(AppDesign.accent)
                Text("Aucun objectif défini")
                    .font(AppTypography.rowTitle)
                    .fontWeight(.semibold)
                Text("Définis un objectif pour suivre ta progression")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
                    .multilineTextAlignment(.center)
                Button {
                    showAddSheet = true
                } label: {
                    Text("Créer un objectif")
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .background(AppDesign.accentFill)
                        .clipShape(Capsule())
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
    }

    private var summarySection: some View {
        let active = goals.filter { !$0.isCompleted }
        let totalTarget = active.reduce(0) { $0 + $1.targetAmount }
        let totalCurrent = active.reduce(0) { $0 + $1.currentAmount }
        let globalProgress = totalTarget > 0 ? totalCurrent / totalTarget : 0

        return Section {
            VStack(spacing: 10) {
                HStack {
                    Text("Progression globale")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    Spacer()
                    Text("\(Int(globalProgress * 100))%")
                        .font(.subheadline)
                        .fontWeight(.bold)
                        .foregroundStyle(AppDesign.accent)
                }
                ProgressView(value: globalProgress)
                    .tint(AppDesign.accent)
                HStack {
                    Text(totalCurrent.currencyFormatted)
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                        .blur(radius: maskAmounts ? 4 : 0)
                    Spacer()
                    Text("sur \(totalTarget.currencyFormatted)")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                        .blur(radius: maskAmounts ? 4 : 0)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func goalRow(_ goal: SavingsGoal) -> some View {
        Button {
            goalToEdit = goal
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(goal.color.opacity(0.15))
                        .frame(width: 40, height: 40)
                    Image(systemName: goal.icon)
                        .font(.system(size: AppTypography.iconSizeSmall))
                        .foregroundStyle(goal.color)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(goal.name)
                            .font(AppTypography.rowTitle)
                            .fontWeight(.semibold)
                            .foregroundStyle(AppDesign.titleColor)
                        if goal.isCompleted {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(AppDesign.emerald)
                        }
                    }

                    ProgressView(value: goal.progress)
                        .tint(goal.isCompleted ? AppDesign.emerald : goal.color)

                    HStack {
                        Text(goal.currentAmount.currencyFormatted)
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                            .blur(radius: maskAmounts ? 4 : 0)
                        Text("/")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                        Text(goal.targetAmount.currencyFormatted)
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                            .blur(radius: maskAmounts ? 4 : 0)
                        Spacer()
                        if let deadline = goal.deadline, !goal.isCompleted {
                            Text(deadline, format: .dateTime.month(.abbreviated).year().locale(Locale(identifier: "fr_FR")))
                                .font(.caption2)
                                .foregroundStyle(deadline < Date() ? AppDesign.rose : AppDesign.captionColor)
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    private func deleteGoal(_ goal: SavingsGoal) {
        HapticService.heavyTap()
        modelContext.delete(goal)
        modelContext.safeSave()
    }
}

// MARK: - Add Sheet

struct AddSavingsGoalSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var targetAmount = ""
    @State private var selectedIcon = "target"
    @State private var selectedColor = "#2D6A4F"
    @State private var hasDeadline = false
    @State private var deadline = Calendar.current.date(byAdding: .month, value: 6, to: Date()) ?? Date()

    var body: some View {
        NavigationStack {
            Form {
                Group {
                     Section {
                        TextField("Nom (ex: Vacances)", text: $name)
                            .font(AppTypography.rowTitle)
                        TextField("Montant cible (€)", text: $targetAmount)
                            .font(AppTypography.rowTitle)
                            .keyboardType(.decimalPad)
                    } header: {
                        Text("Objectif")
                            .font(AppTypography.sectionHeader)
                    }

                    Section("Apparence") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                            ForEach(SavingsGoal.availableIcons, id: \.self) { icon in
                                Button {
                                    selectedIcon = icon
                                    HapticService.selection()
                                } label: {
                                    Image(systemName: icon)
                                        .font(.system(size: AppTypography.iconSizeMedium))
                                        .frame(width: 40, height: 40)
                                        .background(selectedIcon == icon ? (Color(hex: selectedColor) ?? AppDesign.accent).opacity(0.2) : Color.clear)
                                        .clipShape(Circle())
                                        .foregroundStyle(selectedIcon == icon ? (Color(hex: selectedColor) ?? AppDesign.accent) : AppDesign.captionColor)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 8) {
                            ForEach(SavingsGoal.availableColors, id: \.self) { hex in
                                Button {
                                    selectedColor = hex
                                    HapticService.selection()
                                } label: {
                                    Circle()
                                        .fill(Color(hex: hex) ?? .green)
                                        .frame(width: 28, height: 28)
                                        .overlay {
                                            if selectedColor == hex {
                                                Circle().stroke(.white, lineWidth: 2)
                                                Circle().stroke(Color(hex: hex) ?? .green, lineWidth: 4).padding(-2)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                     Section {
                        Toggle("Date cible", isOn: $hasDeadline)
                            .font(AppTypography.rowTitle)
                        if hasDeadline {
                            DatePicker("Échéance", selection: $deadline, displayedComponents: .date)
                                .font(AppTypography.rowTitle)
                        }
                    }
                }.listRowBackground(AppDesign.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .navigationTitle("Nouvel objectif")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                AppToolbarItem(placement: .confirmationAction) {
                    Button("Créer") {
                        save()
                    }
                    .disabled(name.isEmpty || (Double(targetAmount.replacingOccurrences(of: ",", with: ".")) ?? 0) <= 0)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("OK") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
                }
            }
        }
    }

    private func save() {
        let amount = Double(targetAmount.replacingOccurrences(of: ",", with: ".")) ?? 0
        let goal = SavingsGoal(
            name: name,
            targetAmount: amount,
            icon: selectedIcon,
            colorHex: selectedColor,
            deadline: hasDeadline ? deadline : nil
        )
        modelContext.insert(goal)
        modelContext.safeSave()
        HapticService.transactionSaved()
        dismiss()
    }
}

// MARK: - Edit Sheet

struct EditSavingsGoalSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Bindable var goal: SavingsGoal
    @State private var addAmount = ""

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Progression") {
                        VStack(spacing: 8) {
                            ProgressView(value: goal.progress)
                                .tint(goal.color)
                                .scaleEffect(y: 2)
                            HStack {
                                Text("\(Int(goal.progress * 100))%")
                                    .font(.title2)
                                    .fontWeight(.bold)
                                    .foregroundStyle(goal.color)
                                Spacer()
                                Text("Reste \(goal.remaining.currencyFormatted)")
                                    .font(.subheadline)
                                    .foregroundStyle(AppDesign.captionColor)
                            }
                        }
                        .padding(.vertical, 8)
                    }

                     Section {
                        HStack {
                            TextField("Montant (€)", text: $addAmount)
                                .font(AppTypography.rowTitle)
                                .keyboardType(.decimalPad)
                            Button("Ajouter") {
                                let amount = Double(addAmount.replacingOccurrences(of: ",", with: ".")) ?? 0
                                guard amount > 0 else { return }
                                goal.currentAmount += amount
                                if goal.currentAmount >= goal.targetAmount {
                                    goal.isCompleted = true
                                }
                                modelContext.safeSave()
                                HapticService.transactionSaved()
                                addAmount = ""
                            }
                            .font(AppTypography.rowTitle)
                            .fontWeight(.semibold)
                            .disabled((Double(addAmount.replacingOccurrences(of: ",", with: ".")) ?? 0) <= 0)
                        }
                    } header: {
                        Text("Ajouter un versement")
                            .font(AppTypography.sectionHeader)
                    }

                    Section("Détails") {
                        HStack {
                            Text("Objectif")
                            Spacer()
                            Text(goal.targetAmount.currencyFormatted)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                        HStack {
                            Text("Épargné")
                            Spacer()
                            Text(goal.currentAmount.currencyFormatted)
                                .foregroundStyle(AppDesign.emerald)
                        }
                        if let monthly = goal.monthlyNeeded, !goal.isCompleted {
                            HStack {
                                Text("Mensuel nécessaire")
                                Spacer()
                                Text(monthly.currencyFormatted)
                                    .foregroundStyle(AppDesign.captionColor)
                            }
                        }
                        if let deadline = goal.deadline {
                            HStack {
                                Text("Échéance")
                                Spacer()
                                Text(deadline, format: .dateTime.day().month().year().locale(Locale(identifier: "fr_FR")))
                                    .foregroundStyle(deadline < Date() && !goal.isCompleted ? AppDesign.rose : AppDesign.captionColor)
                            }
                        }
                    }

                    if goal.isCompleted {
                        Section {
                            Button("Marquer comme en cours") {
                                goal.isCompleted = false
                                modelContext.safeSave()
                            }
                        }
                    }
                }.listRowBackground(AppDesign.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .navigationTitle(goal.name)
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("OK") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
                }
            }
        }
    }
}
