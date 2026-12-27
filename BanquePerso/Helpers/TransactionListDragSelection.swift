import SwiftUI

/// Cadres Y des lignes (dans un `coordinateSpace` nommé) pour le glissement de sélection type iOS.
enum TransactionRowIndexYBoundsKey: PreferenceKey {
    static var defaultValue: [Int: ClosedRange<CGFloat>] = [:]
    static func reduce(value: inout [Int: ClosedRange<CGFloat>], nextValue: () -> [Int: ClosedRange<CGFloat>]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// Utilitaires pour sélectionner / désélectionner une plage en glissant verticalement.
enum TransactionDragSelection {
    /// Index de ligne dont la bande contient `y`, ou la ligne la plus proche.
    static func index(atY y: CGFloat, bounds: [Int: ClosedRange<CGFloat>]) -> Int? {
        for (index, range) in bounds where range.contains(y) {
            return index
        }
        var best: Int?
        var bestDist: CGFloat = .infinity
        for (index, range) in bounds {
            let mid = (range.lowerBound + range.upperBound) / 2
            let d = abs(y - mid)
            if d < bestDist {
                bestDist = d
                best = index
            }
        }
        return best
    }

    /// Met à jour `selectedIds` : union ou soustraction de la plage `[lo...hi]` selon l’état de la ligne de départ au début du geste.
    static func applyRange(
        lo: Int,
        hi: Int,
        orderedIds: [UUID],
        dragInitialSelection: Set<UUID>,
        startWasSelected: Bool,
        into selectedIds: inout Set<UUID>
    ) {
        guard lo >= 0, hi < orderedIds.count, lo <= hi else { return }
        let rangeIds = Set(orderedIds[lo ... hi])
        if startWasSelected {
            selectedIds = dragInitialSelection.subtracting(rangeIds)
        } else {
            selectedIds = dragInitialSelection.union(rangeIds)
        }
    }
}

extension View {
    /// Enregistre la position verticale de la ligne `flatIndex` pour le glissement de sélection.
    func transactionRowIndexBoundsMarker(flatIndex: Int, coordinateSpace: String) -> some View {
        background(
            GeometryReader { g in
                let f = g.frame(in: .named(coordinateSpace))
                Color.clear.preference(
                    key: TransactionRowIndexYBoundsKey.self,
                    value: [flatIndex: f.minY ... f.maxY]
                )
            }
        )
    }

    /// N’enregistre les bornes que lorsque le mode sélection est actif (évite des préférences inutiles).
    @ViewBuilder
    func transactionRowDragMarker(selectionMode: Bool, flatIndex: Int, coordinateSpace: String) -> some View {
        if selectionMode {
            self.transactionRowIndexBoundsMarker(flatIndex: flatIndex, coordinateSpace: coordinateSpace)
        } else {
            self
        }
    }

    /// `simultaneousGesture` seulement si `condition` est vraie (évite les conflits avec le glissement de sélection).
    @ViewBuilder
    func simultaneousGestureWhen<G: Gesture>(_ condition: Bool, gesture: () -> G) -> some View {
        if condition {
            self.simultaneousGesture(gesture())
        } else {
            self
        }
    }
}
