import SwiftUI
import SwiftData
import UIKit

struct CategoriesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }

    @State private var showAddCategory = false
    @State private var categoryToEdit: Category? = nil
    @State private var categoryToDelete: Category? = nil

    var body: some View {
        VStack(spacing: 0) {
            List {
                    Group {
                        Section {
                            ForEach(categories) { category in
                                CategoryRow(category: category, maskAmounts: maskAmounts)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        HapticService.selection()
                                        categoryToEdit = category
                                    }
                                    .swipeActions(edge: .trailing) {
                                        Button(role: .destructive) {
                                            HapticService.heavyTap()
                                            categoryToDelete = category
                                        } label: {
                                            Label("Supprimer", systemImage: "trash")
                                        }
                                    }
                            }
                            .onMove(perform: reorder)
                        }
                    }.appRowBackground()
                }
                .appListStyle()
                .scrollContentBackground(.hidden)
            }
            .background(AppDesign.background)
            .navigationTitle("Catégories")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAddCategory = true
                    } label: {
                        Image(systemName: CurveDesign.isActive ? "plus" : "plus.circle.fill")
                            .font(CurveDesign.isActive ? .callout.weight(.semibold) : .title2)
                            .foregroundStyle(CurveDesign.barAccent)
                    }
                }
                AppToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
            }
            .sheet(isPresented: $showAddCategory) {
                EditCategoryView(existingCount: categories.count)
            }
            .sheet(item: $categoryToEdit) { cat in
                EditCategoryView(category: cat, existingCount: categories.count)
            }
            .alert("Supprimer cette catégorie ?", isPresented: Binding(
                get: { categoryToDelete != nil },
                set: { if !$0 { categoryToDelete = nil } }
            )) {
                Button("Annuler", role: .cancel) { categoryToDelete = nil }
                Button("Supprimer", role: .destructive) {
                    if let cat = categoryToDelete {
                        modelContext.delete(cat)
                        modelContext.safeSave()
                    }
                    categoryToDelete = nil
                }
            } message: {
                Text("Les transactions ne seront pas supprimées et apparaîtront comme non catégorisées.")
            }
    }

    private func reorder(from source: IndexSet, to destination: Int) {
        var reordered = categories
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, cat) in reordered.enumerated() {
            cat.sortOrder = index
        }
        modelContext.safeSave()
        HapticService.selection()
    }
}

// MARK: - Ligne catégorie
struct CategoryRow: View {
    let category: Category
    var maskAmounts: Bool = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(category.color.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: category.icon)
                    .foregroundStyle(category.color)
                    .font(.system(size: AppTypography.iconSizeSmall))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(category.name)
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AppDesign.titleColor)
                if let budget = category.budgetAmount, budget > 0 {
                    Text("Budget \(Int(budget)) €/mois")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                        .blur(radius: maskAmounts ? 12 : 0)
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(Color(.tertiaryLabel))
        }
    }
}

// MARK: - Vue d'édition / création de catégorie
struct EditCategoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(ProfilePreferences.self) private var prefs

    var category: Category?
    let existingCount: Int

    @State private var name: String = ""
    @State private var selectedIcon: String = "tag.fill"
    @State private var selectedColor: Color = Color(hex: "#5B9A8B")!
    @State private var budgetText: String = ""
    @State private var showNameError = false
    @State private var showDeleteConfirmation = false

    private var isEditing: Bool { category != nil }

    private let availableIcons: [String] = [
        // Alimentation & courses
        "cart.fill", "fork.knife", "bag.fill", "basket.fill", "cup.and.saucer.fill",
        "wineglass.fill", "birthday.cake.fill", "takeoutbag.and.cup.and.straw.fill",
        "carrot.fill", "applelogo", "fish.fill", "leaf.circle.fill",
        "utensils", "takeoutbag.fill", "bag.badge.plus",
        "fork.knife.circle.fill", "sparkles",
        // Transports
        "car.fill", "tram.fill", "bicycle", "fuelpump.fill", "airplane", "bus.fill",
        "train.side.front.car", "ferry.fill", "sailboat.fill", "scooter", "tram.circle.fill",
        // Logement & maison
        "house.fill", "sofa.fill", "wrench.fill", "lightbulb.fill", "drop.fill",
        "bolt.fill", "flame.fill", "wifi",
        "sparkles.square.filled", "sun.max.fill", "moon.stars.fill", "thermometer.sun.fill",
        "washer", "shower.fill", "hammer.fill",
        // Loisirs
        "gamecontroller.fill", "tv.fill", "music.note", "headphones", "camera.fill",
        "ticket.fill", "book.fill", "paintbrush.fill",
        "theatermasks.fill", "film.fill", "guitars.fill", "sportscourt", "lanyardcard",
        // Sport & santé
        "dumbbell.fill", "figure.run", "figure.walk", "heart.fill",
        "stethoscope", "pill.fill", "cross.case.fill",
        "bandage.fill", "brain.head.profile", "lungs.fill", "syringe", "medkit.fill",
        // Enfants & animaux
        "figure.2.and.child.holdinghands", "pawprint.fill", "leaf.fill",
        "person.fill", "person.2.fill", "person.3.fill", "heart.circle.fill",
        "figure.and.child.holdinghands", "dog.fill", "cat.fill",
        // Shopping & cadeaux
        "tshirt.fill", "tag.fill", "gift.fill", "watch.analog",
        "scissors", "shippingbox.fill", "envelope.open.fill",
        "creditcard.fill", "cart.circle.fill",
        // Finances & admin
        "banknote.fill", "creditcard.fill", "repeat.circle.fill",
        "doc.text.fill", "envelope.fill", "calendar",
        "receipt.fill", "doc.richtext.fill", "doc.badge.plus", "building.columns.fill",
        // Travail & services
        "briefcase.fill", "phone.fill", "graduationcap.fill",
        "wrench.and.screwdriver.fill", "building.2", "person.badge.plus",
        // Divers
        "star.fill", "umbrella.fill", "mug.fill", "popcorn.fill", "wind",
        "ellipsis.circle.fill", "shield.checkerboard", "globe.americas.fill",
        "wand.and.stars", "bicycle.circle.fill", "car.2.fill",
        "trafficlight.green.fill", "trafficlight.yellow.fill", "trafficlight.red.fill"
    ]

    /// Filtre les SF Symbols invalides pour éviter les icônes vides.
    private var validIcons: [String] {
        availableIcons.filter { UIImage(systemName: $0) != nil }
    }

    // La 6e couleur (anciennement vert forêt fixe) suit la couleur d'accent du thème actif.
    private var presetColors: [Color] {
        let accent = prefs.currentTheme.accentFill
        let accentDark = prefs.currentTheme.accentDark
        return [
            Color(hex: "#E07A5F")!, Color(hex: "#C1846B")!, Color(hex: "#D4A373")!,
            Color(hex: "#D4C27A")!, Color(hex: "#81B29A")!, accent,
            Color(hex: "#5B9A8B")!, Color(hex: "#7CAFA4")!, Color(hex: "#6B8AA3")!,
            Color(hex: "#A78BBA")!, Color(hex: "#9C7DB8")!, Color(hex: "#9CA3AF")!,
            Color(hex: "#B5654F")!, Color(hex: "#8B9A6B")!, Color(hex: "#6B8E9E")!,
            Color(hex: "#B8A9C9")!, Color(hex: "#6BB89A")!, Color(hex: "#D4A054")!,
            Color(hex: "#C97B8B")!, Color(hex: "#5C7C8C")!, accentDark,
            Color(hex: "#E8A87C")!, Color(hex: "#7B6B8A")!,
        ]
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Nom de la catégorie", text: $name)
                            .font(AppTypography.rowTitle)
                        if showNameError {
                            Text("Le nom ne peut pas être vide")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.rose)
                        }
                    } header: {
                        Text("Nom")
                            .font(AppTypography.sectionHeader)
                    }

                    Section("Aperçu") {
                        HStack(spacing: 14) {
                            ZStack {
                                Circle()
                                    .fill(selectedColor.opacity(0.15))
                                    .frame(width: 44, height: 44)
                                Image(systemName: selectedIcon)
                                    .foregroundStyle(selectedColor)
                                    .font(.system(size: AppTypography.iconSizeMedium))
                            }
                            Text(name.isEmpty ? "Nom de la catégorie" : name)
                                .foregroundStyle(name.isEmpty ? AppDesign.captionColor : AppDesign.titleColor)
                        }
                    }

                    Section {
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
                                        HapticService.lightTap()
                                    }
                            }
                        }
                        .padding(.vertical, 8)
                    } header: {
                        Text("Couleur")
                            .font(AppTypography.sectionHeader)
                    }
                    Section {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                            // `id: \.self` peut poser problème si la liste contient des doublons d'icônes :
                            // SwiftUI peut alors supprimer une cellule et créer une "case vide".
                            ForEach(Array(validIcons.enumerated()), id: \.offset) { _, icon in
                                ZStack {
                                    Circle()
                                        .fill(selectedIcon == icon ? selectedColor.opacity(0.2) : Color(.tertiarySystemFill))
                                        .frame(width: 44, height: 44)
                                    Image(systemName: icon)
                                        .foregroundStyle(selectedIcon == icon ? selectedColor : AppDesign.captionColor)
                                        .font(.system(size: AppTypography.iconSizeMedium))
                                }
                                .overlay(
                                    Circle()
                                        .strokeBorder(selectedIcon == icon ? selectedColor : .clear, lineWidth: 2)
                                )
                                .onTapGesture {
                                    selectedIcon = icon
                                    HapticService.lightTap()
                                }
                            }
                        }
                        .padding(.vertical, 8)
                    } header: {
                        Text("Icône")
                            .font(AppTypography.sectionHeader)
                    }


                    Section {
                        HStack {
                            TextField("Pas de limite", text: $budgetText)
                                .font(AppTypography.rowTitle)
                                .keyboardType(.decimalPad)
                            Text("€ / mois")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    } header: {
                        Text("Budget mensuel")
                            .font(AppTypography.sectionHeader)
                    }

                    if category != nil {
                        Section {
                            Button(role: .destructive) {
                                    HapticService.heavyTap()
                                showDeleteConfirmation = true
                            } label: {
                                Label("Supprimer la catégorie", systemImage: "trash")
                            }
                        }
                    }
                }.listRowBackground(AppDesign.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .navigationTitle(isEditing ? "Modifier" : "Nouvelle catégorie")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { dismiss() }
                }
                AppToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 16) {
                        if category != nil {
                            Button(role: .destructive) {
                                HapticService.heavyTap()
                                showDeleteConfirmation = true
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                        Button(isEditing ? "Modifier" : "Créer") {
                            save()
                        }
                        .fontWeight(.semibold)
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("OK") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
                }
            }
            .alert("Supprimer cette catégorie ?", isPresented: $showDeleteConfirmation) {
                Button("Annuler", role: .cancel) {}
                Button("Supprimer", role: .destructive) {
                    HapticService.heavyTap()
                    if let cat = category {
                        modelContext.delete(cat)
                        modelContext.safeSave()
                    }
                    dismiss()
                }
            } message: {
                Text("Les transactions ne seront pas supprimées et apparaîtront comme non catégorisées. Les catégories par défaut pourront être réajoutées depuis les réglages si besoin.")
                    .font(AppTypography.rowSubtitle)
            }
            .onAppear {
                if let cat = category {
                    name = cat.name
                    selectedIcon = cat.icon
                    selectedColor = cat.color
                    if let budget = cat.budgetAmount, budget > 0 {
                        budgetText = String(format: "%.0f", budget)
                    }
                }
            }
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showNameError = true
            return
        }

        let budget = Double(budgetText.replacingOccurrences(of: ",", with: "."))
        if let cat = category {
            cat.name = trimmed
            cat.icon = selectedIcon
            cat.colorHex = selectedColor.hexString
            cat.budgetAmount = (budget ?? 0) > 0 ? budget : nil
        } else {
            let newCat = Category(
                name: trimmed,
                icon: selectedIcon,
                colorHex: selectedColor.hexString,
                isDefault: false,
                sortOrder: existingCount,
                budgetAmount: (budget ?? 0) > 0 ? budget : nil
            )
            modelContext.insert(newCat)
        }

        modelContext.safeSave()
        HapticService.mediumTap()
        dismiss()
    }
}

// MARK: - Règles de catégorisation automatique

/// Gestion des règles de catégorisation automatique.
/// Chaque règle : si le libellé contient le mot-clé → applique la catégorie.
struct AutoRulesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \AutoCategorizationRule.sortOrder) private var rules: [AutoCategorizationRule]
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    @State private var showAddRule = false
    @State private var ruleToEdit: AutoCategorizationRule? = nil
    @State private var applyResultMessage: String? = nil
    @State private var isApplyingRules = false

    var body: some View {
        List {
            Group {
                if rules.isEmpty {
                    Section {
                        VStack(spacing: 12) {
                            Image(systemName: "wand.and.stars")
                                .font(.largeTitle)
                                .foregroundStyle(AppDesign.captionColor)
                            Text("Aucune règle")
                                .font(AppTypography.rowTitle)
                                .fontWeight(.semibold)
                            Text("Ajoutez des règles pour catégoriser automatiquement vos dépenses à l'import (ex : \"LIDL\" → Alimentation).")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section {
                        ForEach(rules) { rule in
                            AutoRuleRow(rule: rule, categories: categories)
                                .contentShape(Rectangle())
                                .onTapGesture { ruleToEdit = rule }
                                .swipeActions(edge: .leading) {
                                    Button {
                                        rule.isActive.toggle()
                                        modelContext.safeSave()
                                    } label: {
                                        Label(rule.isActive ? "Désactiver" : "Activer",
                                              systemImage: rule.isActive ? "pause.circle" : "play.circle")
                                    }
                                    .tint(rule.isActive ? AppDesign.orange : AppDesign.emerald)
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        modelContext.delete(rule)
                                        modelContext.safeSave()
                                    } label: {
                                        Label("Supprimer", systemImage: "trash")
                                    }
                                }
                        }
                        .onMove(perform: reorder)
                    } footer: {
                        Text("Glissez pour réordonner. Les règles sont appliquées dans l'ordre (la première correspondance gagne).")
                            .font(AppTypography.rowSubtitle)
                    }
                }

                Section {
                    Button {
                        guard !isApplyingRules else { return }
                        isApplyingRules = true
                        applyResultMessage = nil
                        Task { @MainActor in
                            applyRulesToExisting()
                            isApplyingRules = false
                        }
                    } label: {
                        if isApplyingRules {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Label("Appliquer à toutes les transactions", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .disabled(isApplyingRules)
                    if let msg = applyResultMessage {
                        Text(msg)
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                } header: {
                    Text("Actions")
                } footer: {
                    Text("Re-catégorise les dépenses déjà importées qui correspondent à une règle active. Utile après avoir ajouté de nouvelles règles.")
                        .font(AppTypography.rowSubtitle)
                }
            }.appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Règles auto")
        .appPageHeader()
        .toolbar {
            AppToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddRule = true
                } label: {
                    Image(systemName: CurveDesign.isActive ? "plus" : "plus.circle.fill")
                        .font(CurveDesign.isActive ? .callout.weight(.semibold) : .title2)
                        .foregroundStyle(CurveDesign.barAccent)
                }
            }
            AppToolbarItem(placement: .topBarLeading) {
                EditButton()
            }
        }
        .sheet(isPresented: $showAddRule) {
            EditRuleView(existingCount: rules.count)
        }
        .sheet(item: $ruleToEdit) { rule in
            EditRuleView(rule: rule, existingCount: rules.count)
        }
    }

    private func reorder(from source: IndexSet, to destination: Int) {
        var reordered = rules
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, rule) in reordered.enumerated() {
            rule.sortOrder = index
        }
        modelContext.safeSave()
    }

    private func applyRulesToExisting() {
        let count = AutoCategorizationRule.applyRulesToAllTransactions(context: modelContext)
        applyResultMessage = count > 0 ? "\(count) transaction(s) re-catégorisée(s)." : "Aucune transaction à mettre à jour."
    }
}

// MARK: - Ligne règle
private struct AutoRuleRow: View {
    let rule: AutoCategorizationRule
    let categories: [Category]

    private var category: Category? {
        categories.first { $0.id == rule.categoryId }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: rule.isActive ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(rule.isActive ? AppDesign.emerald : AppDesign.captionColor)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text("« \(rule.keyword) »")
                    .font(.body)
                    .fontWeight(.medium)
                if let cat = category {
                    HStack(spacing: 4) {
                        Image(systemName: cat.icon)
                            .font(.caption2)
                            .foregroundStyle(cat.color)
                        Text(cat.name)
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                } else {
                    Text("Catégorie introuvable")
                        .font(.caption)
                        .foregroundStyle(AppDesign.rose)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor.opacity(0.5))
        }
        .opacity(rule.isActive ? 1 : 0.5)
    }
}

// MARK: - Formulaire ajout / édition d'une règle
struct EditRuleView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    var rule: AutoCategorizationRule? = nil
    let existingCount: Int

    @State private var keyword: String = ""
    @State private var selectedCategoryId: UUID? = nil
    @State private var isActive: Bool = true
    @State private var showKeywordError = false

    private var isEditing: Bool { rule != nil }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Mot-clé de la règle", text: $keyword)
                            .font(AppTypography.rowTitle)
                        if showKeywordError {
                            Text("Le mot-clé ne peut pas être vide")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.rose)
                        }
                    } header: {
                        Text("Mot-clé")
                            .font(AppTypography.sectionHeader)
                    }

                    Section {
                        ForEach(categories) { cat in
                            Button {
                                selectedCategoryId = cat.id
                            } label: {
                                HStack(spacing: 10) {
                                    ZStack {
                                        Circle()
                                            .fill(cat.color.opacity(0.15))
                                            .frame(width: 32, height: 32)
                                        Image(systemName: cat.icon)
                                            .font(.system(size: AppTypography.iconSizeSmall))
                                            .foregroundStyle(cat.color)
                                    }
                                    Text(cat.name)
                                        .font(AppTypography.rowTitle)
                                        .foregroundStyle(AppDesign.titleColor)
                                    Spacer()
                                    if selectedCategoryId == cat.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(AppDesign.accent)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("Catégorie à appliquer")
                            .font(AppTypography.sectionHeader)
                    }

                    Section {
                        Toggle("Règle active", isOn: $isActive)
                            .font(AppTypography.rowTitle)
                    } footer: {
                        Text("Une règle inactive ne s'applique pas à l'import ni à l'action « Appliquer à toutes ».")
                            .font(AppTypography.rowSubtitle)
                    }
                }.listRowBackground(AppDesign.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .navigationTitle(isEditing ? "Modifier la règle" : "Nouvelle règle")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { dismiss() }
                }
                AppToolbarItem(placement: .topBarTrailing) {
                    Button(isEditing ? "Modifier" : "Créer") { save() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                if let r = rule {
                    keyword = r.keyword
                    selectedCategoryId = r.categoryId
                    isActive = r.isActive
                }
            }
        }
    }

    private func save() {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showKeywordError = true
            return
        }
        guard let catId = selectedCategoryId else {
            showKeywordError = true
            return
        }
        if let r = rule {
            r.keyword = trimmed
            r.categoryId = catId
            r.isActive = isActive
        } else {
            let newRule = AutoCategorizationRule(
                keyword: trimmed,
                categoryId: catId,
                isActive: isActive,
                sortOrder: existingCount
            )
            modelContext.insert(newRule)
        }
        modelContext.safeSave()
        dismiss()
    }
}
