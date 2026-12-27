import SwiftUI

/// Vue de sélection des comptes EB à associer au profil courant.
/// Apparaît automatiquement après un OAuth CIC si plusieurs comptes courants sont retournés.
struct EBAccountSelectionView: View {
    let accounts: [EBAccount]
    let onConfirm: (Set<String>) -> Void

    @State private var selectedUids: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(accounts) { account in
                        Toggle(isOn: Binding(
                            get: { selectedUids.contains(account.uid) },
                            set: { on in
                                if on { selectedUids.insert(account.uid) }
                                else { selectedUids.remove(account.uid) }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.name ?? "Compte")
                                    .font(AppTypography.rowTitle)
                                    .foregroundStyle(AppDesign.titleColor)
                                if let iban = account.iban {
                                    Text(iban)
                                        .font(AppTypography.rowSubtitle)
                                        .foregroundStyle(AppDesign.captionColor)
                                } else {
                                    Text(account.cashAccountType ?? "")
                                        .font(AppTypography.rowSubtitle)
                                        .foregroundStyle(AppDesign.captionColor)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .appRowBackground()
                    }
                } header: {
                    Text("Comptes disponibles sur ce profil")
                } footer: {
                    Text("Activez uniquement les comptes qui appartiennent à ce profil. Les autres ne seront pas synchronisés ici — ils peuvent être activés sur un autre profil.")
                }
            }
            .appListStyle()
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .navigationTitle("Comptes de ce profil")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .confirmationAction) {
                    Button("Confirmer") {
                        onConfirm(selectedUids)
                    }
                    .disabled(selectedUids.isEmpty)
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                // Tous les comptes sont sélectionnés par défaut
                selectedUids = Set(accounts.map(\.uid))
            }
        }
    }
}
