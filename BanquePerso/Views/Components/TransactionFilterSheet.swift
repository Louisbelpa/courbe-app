import SwiftUI

/// Sheet filtres (type + catégorie)
struct TransactionFilterSheet: View {
    @Binding var selectedType: TransactionType?
    @Binding var selectedCategory: Category?
    let categories: [Category]
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    typeRow("Toutes", nil)
                    typeRow("Dépenses", .expense)
                    typeRow("Revenus", .income)
                } header: {
                    Text("Type")
                }

                Section {
                    categoryRow(nil)
                    ForEach(categories) { cat in
                        categoryRow(cat)
                    }
                } header: {
                    Text("Catégorie")
                }
            }
            .navigationTitle("Filtres")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .topBarLeading) {
                    Button("Réinitialiser") {
                        selectedType = nil
                        selectedCategory = nil
                    }
                    .foregroundStyle(CurveDesign.barAccent)
                }
                AppToolbarItem(placement: .topBarTrailing) {
                    Button("OK") { onDismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func typeRow(_ label: String, _ type: TransactionType?) -> some View {
        Button {
            selectedType = type
        } label: {
            HStack {
                if type == .expense {
                    Image(systemName: "arrow.up.circle.fill").foregroundStyle(AppDesign.expense)
                } else if type == .income {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(AppDesign.accent)
                } else {
                    Image(systemName: "circle").foregroundStyle(AppDesign.captionColor)
                }
                Text(label)
                Spacer()
                if selectedType == type {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(AppDesign.accent)
                }
            }
        }
    }

    private func categoryRow(_ category: Category?) -> some View {
        Button {
            selectedCategory = category
        } label: {
            HStack {
                if let cat = category {
                    Image(systemName: cat.icon)
                        .foregroundStyle(cat.color)
                        .frame(width: 24, alignment: .center)
                    Text(cat.name)
                } else {
                    Image(systemName: "tag")
                        .foregroundStyle(AppDesign.captionColor)
                        .frame(width: 24, alignment: .center)
                    Text("Toutes les catégories")
                }
                Spacer()
                if selectedCategory?.id == category?.id {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(AppDesign.accent)
                }
            }
        }
    }
}

