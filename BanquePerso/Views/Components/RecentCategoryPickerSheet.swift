import SwiftUI
import SwiftData

struct RecentCategoryPickerSheet: View {
    let selectedIds: Set<UUID>
    let categories: [Category]
    let onDone: () -> Void
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(categories) { category in
                Button {
                    applyCategory(category)
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                .fill(category.color.opacity(0.2))
                                .frame(width: 36, height: 36)
                            Image(systemName: category.icon)
                                .font(.system(size: 16))
                                .foregroundStyle(category.color)
                        }
                        Text(category.name)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
                .appRowBackground()
            }
            .appListStyle()
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .navigationTitle("Catégoriser")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
            }
        }
    }

    private func applyCategory(_ category: Category) {
        guard !selectedIds.isEmpty else { dismiss(); return }
        var descriptor = FetchDescriptor<Transaction>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = max(selectedIds.count * 5, 200)
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        let matching = fetched.filter { selectedIds.contains($0.id) }
        for tx in matching where tx.type == .expense {
            tx.category = category
        }
        modelContext.safeSave()
        AppEventBus.shared.emitTransactionsChanged()
        onDone()
        dismiss()
    }
}
