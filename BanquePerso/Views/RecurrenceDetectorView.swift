import SwiftUI
import SwiftData

/// Écran de détection de récurrence avec segmented control :
/// 1. Charges récurrentes (existantes, lecture seule)
/// 2. Charges détectées (suggestions à valider)
struct RecurrenceDetectorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(ProfilePreferences.self) private var prefs

    @State private var existing: [RecurrenceDetector.RecurrenceSuggestion] = []
    @State private var suggestions: [RecurrenceDetector.RecurrenceSuggestion] = []
    @State private var isLoading = true
    @State private var selectedIds: Set<String> = []
    @State private var selectedTab: Int = 0

    private var selectedCount: Int {
        suggestions.filter { selectedIds.contains($0.id) }.count
    }

    private var totalRecurringAmount: Double {
        // Une charge annuelle ne pèse qu'un douzième de son montant par mois.
        existing.reduce(0) { $0 + Transaction.monthlyEquivalent(of: $1.averageAmount, frequency: $1.frequency) }
    }

    var body: some View {
        Group {
            if CurveDesign.isActive {
                curveContent
            } else if isLoading {
                VStack(spacing: 16) {
                    ProgressView()
                    Text("Analyse des transactions…")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if existing.isEmpty && suggestions.isEmpty {
                emptyState
            } else {
                mainContent
            }
        }
        .background(AppDesign.background)
        .navigationTitle("Récurrences")
        .appPageHeader(isLoading ? nil : curveReading, isMasked: prefs.maskAmounts)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isLoading && selectedTab == 1 && !suggestions.isEmpty {
                confirmBar
            }
        }
        .task {
            let result = RecurrenceDetector.detectAll(context: modelContext)
            existing = result.existing
            suggestions = result.suggestions
            selectedIds = Set(result.suggestions.map(\.id))
            isLoading = false
            // On vient ici pour les nouvelles charges : les montrer d'abord, s'il y en a.
            if CurveDesign.isActive, !suggestions.isEmpty { selectedTab = 1 }
        }
    }

    // MARK: - Affichage en courbe

    private var curveReading: CurveReading {
        CurveReading(label: "Tes charges récurrentes, par mois", value: totalRecurringAmount.currencyFormatted, figures: [
            CurveFigure(label: "Déjà suivies", value: "\(existing.count)"),
            CurveFigure(label: "Repérées", value: "\(suggestions.count)")
        ])
    }

    private var curveContent: some View {
        ScrollView {
            VStack(spacing: CurvePalette.cardSpacing) {
                if isLoading {
                    ProgressView().padding(.top, 60)
                } else {
                    CurveTabs(options: [(1, "Repérées"), (0, "Déjà suivies")], selection: $selectedTab)
                    if selectedTab == 1 { curveSuggestions } else { curveExisting }
                }
            }
            .padding(.horizontal, CurvePalette.cardMargin)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var curveExisting: some View {
        if existing.isEmpty {
            curveMessage("Aucune charge suivie pour le moment.")
        } else {
            CurveCard {
                ForEach(existing) { item in
                    CurveRow(
                        title: BankLabel.pretty(item.merchant), detail: item.frequency.label,
                        value: item.averageAmount.currencyFormatted, isMasked: prefs.maskAmounts, hasInitial: true
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var curveSuggestions: some View {
        if suggestions.isEmpty {
            curveMessage("Rien de nouveau : toutes tes charges régulières sont déjà suivies.")
        } else {
            CurveCard {
                HStack {
                    CurveCardTitle(text: "À suivre ?")
                    Button(selectedIds.count == suggestions.count ? "Tout enlever" : "Tout choisir") {
                        HapticService.selection()
                        selectedIds = selectedIds.count == suggestions.count ? [] : Set(suggestions.map(\.id))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppDesign.accent)
                }
                ForEach(suggestions) { item in
                    let isOn = selectedIds.contains(item.id)
                    Button {
                        HapticService.selection()
                        if selectedIds.remove(item.id) == nil { selectedIds.insert(item.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isOn ? CurvePalette.ink : CurvePalette.dim)
                            CurveRow(
                                title: BankLabel.pretty(item.merchant),
                                detail: "\(item.frequency.label), vue \(item.occurrences) fois",
                                value: item.averageAmount.currencyFormatted,
                                isMasked: prefs.maskAmounts,
                                hasInitial: true
                            )
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }

    private func curveMessage(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(CurvePalette.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 20)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 40))
                .foregroundStyle(AppDesign.captionColor)
            Text("Aucune charge détectée")
                .font(.headline)
                .foregroundStyle(AppDesign.titleColor)
            Text("Lance la détection automatique pour identifier tes abonnements")
                .font(.subheadline)
                .foregroundStyle(AppDesign.captionColor)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Main Content

    private var mainContent: some View {
        VStack(spacing: 0) {
            // Segmented control
            Picker("", selection: $selectedTab) {
                Text("Charges récurrentes").tag(0)
                Text("Charges détectées").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: AppSpacing.section) {
                    if selectedTab == 0 {
                        summaryCard
                        existingList
                    } else {
                        suggestionsSection
                    }
                }
                .padding(.horizontal, AppDesign.horizontalPadding)
                .padding(.top, 8)
                .padding(.bottom, selectedTab == 1 && !suggestions.isEmpty ? 100 : 24)
            }
        }
    }

    // MARK: - Carte résumé

    private var summaryCard: some View {
        AppSectionCard {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Charges récurrentes")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                    Text("\(existing.count)")
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .foregroundStyle(AppDesign.titleColor)
                    Text(existing.count > 1 ? "charges identifiées" : "charge identifiée")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    Text("Total mensuel")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                    Text(totalRecurringAmount.currencyFormatted)
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(AppDesign.titleColor)
                    Text("/mois")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }
        }
    }

    // MARK: - Liste des charges existantes

    private var existingList: some View {
        Group {
            if existing.isEmpty {
                AppSectionCard {
                    HStack(spacing: 12) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(AppDesign.captionColor)
                        Text("Aucune charge récurrente pour le moment.")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(existing.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Divider().padding(.leading, 56)
                        }
                        existingRow(item)
                    }
                }
                .appCard()
            }
        }
    }

    private func existingRow(_ item: RecurrenceDetector.RecurrenceSuggestion) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius, style: .continuous)
                    .fill(AppDesign.accent.opacity(0.10))
                    .frame(width: AppDesign.iconBackgroundSizeSmall, height: AppDesign.iconBackgroundSizeSmall)
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppDesign.accent)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.merchant)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(item.frequency.label)
                        .font(.caption2)
                        .foregroundStyle(AppDesign.captionColor)
                    Text("·")
                        .foregroundStyle(AppDesign.captionColor)
                    Text("\(item.occurrences) occ.")
                        .font(.caption2)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }

            Spacer()

            Text(item.averageAmount.currencyFormatted)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.bodyColor)
        }
        .padding(.horizontal, AppDesign.cardPadding)
        .padding(.vertical, 12)
    }

    // MARK: - Section : Nouvelles suggestions

    private var suggestionsSection: some View {
        Group {
            if suggestions.isEmpty {
                AppSectionCard {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(AppDesign.emerald)
                        Text("Aucune nouvelle charge détectée")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            } else {
                VStack(alignment: .leading, spacing: AppSpacing.titleToContent) {
                    HStack {
                        Text("\(suggestions.count) nouvelle\(suggestions.count > 1 ? "s" : "") détection\(suggestions.count > 1 ? "s" : "")")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(AppDesign.titleColor)
                        Spacer()
                        Button {
                            withAnimation(AppMotion.cardSpring) {
                                if selectedIds.count == suggestions.count {
                                    selectedIds = []
                                } else {
                                    selectedIds = Set(suggestions.map(\.id))
                                }
                            }
                            HapticService.selection()
                        } label: {
                            Text(selectedIds.count == suggestions.count ? "Désélectionner" : "Tout sélectionner")
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundStyle(AppDesign.accent)
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(spacing: 0) {
                        ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                            if index > 0 {
                                Divider().padding(.leading, 56)
                            }
                            suggestionRow(suggestion)
                        }
                    }
                    .appCard()
                }
            }
        }
    }

    private func suggestionRow(_ suggestion: RecurrenceDetector.RecurrenceSuggestion) -> some View {
        let isOn = selectedIds.contains(suggestion.id)
        return Button {
            withAnimation(AppMotion.cardSpring) {
                if isOn {
                    selectedIds.remove(suggestion.id)
                } else {
                    selectedIds.insert(suggestion.id)
                }
            }
            HapticService.selection()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius, style: .continuous)
                        .fill(isOn ? AppDesign.accent.opacity(0.10) : AppDesign.captionColor.opacity(0.06))
                        .frame(width: AppDesign.iconBackgroundSizeSmall, height: AppDesign.iconBackgroundSizeSmall)
                    Image(systemName: isOn ? "checkmark" : "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isOn ? AppDesign.accent : AppDesign.captionColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.merchant)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(AppDesign.titleColor)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text(suggestion.frequency.label)
                            .font(.caption2)
                            .foregroundStyle(AppDesign.accent)
                        Text("·")
                            .foregroundStyle(AppDesign.captionColor)
                        Text("\(suggestion.occurrences) occ.")
                            .font(.caption2)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }

                Spacer()

                Text(suggestion.averageAmount.currencyFormatted)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.titleColor)
            }
            .padding(.horizontal, AppDesign.cardPadding)
            .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Barre de confirmation

    private var confirmBar: some View {
        Button {
            let toApply = suggestions.filter { selectedIds.contains($0.id) }
            RecurrenceDetector.applySuggestions(toApply, context: modelContext)
            HapticService.transactionSaved()
            dismiss()
        } label: {
            Text(selectedCount > 0
                 ? (CurveDesign.isActive
                    ? "Suivre \(selectedCount) charge\(selectedCount > 1 ? "s" : "")"
                    : "Marquer \(selectedCount) comme récurrente\(selectedCount > 1 ? "s" : "")")
                 : "Aucune sélection")
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(selectedCount > 0 ? AppDesign.accentFill : AppDesign.captionColor.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
        }
        .buttonStyle(.plain)
        .disabled(selectedCount == 0)
        .padding(.horizontal, AppDesign.horizontalPadding)
        .padding(.vertical, 12)
        .background(AppDesign.background.opacity(0.98))
    }
}
