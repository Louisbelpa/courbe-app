import SwiftUI
import UIKit

// Cartes blanches posées sous la courbe : un seul style pour tous les écrans.

/// Bloc de contenu. Tout ce qui se lit sous une courbe est dans une carte.
struct CurveCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CurvePalette.card, in: RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
    }
}

/// Titre d'une carte, avec un total ou un lien à droite.
struct CurveCardTitle: View {
    let text: String
    var trailing: String?
    var trailingColor: Color = CurvePalette.dim
    var isMasked = false
    var showsChevron = false

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.headline)
                .foregroundStyle(CurvePalette.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(trailingColor)
                    .blur(radius: isMasked ? 6 : 0)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CurvePalette.dim)
            }
        }
        .lineLimit(1)
        .frame(minHeight: 32)
        .contentShape(Rectangle())
    }
}

/// Carte repliée sur une ligne : ce qui sert rarement reste à une touche. Contenu construit à la première ouverture.
struct CurveFold<Content: View>: View {
    let title: String
    var trailing: String?
    var isMasked = false
    @ViewBuilder let content: () -> Content

    @State private var isOpen = false

    var body: some View {
        CurveCard {
            Button {
                HapticService.selection()
                withAnimation(AppMotion.easeShort) { isOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    CurveCardTitle(text: title, trailing: trailing, isMasked: isMasked)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CurvePalette.dim)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Ouvert" : "Replié")
            FoldReveal(isOpen: isOpen, content: content)
        }
    }
}

/// Barre fine découpée en parts colorées.
struct CurveShareBar: View {
    /// Part de 0 à 1, et sa couleur.
    let parts: [(Double, Color)]

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    Rectangle()
                        .fill(part.1)
                        .frame(width: max(0, geo.size.width * CGFloat(min(1, max(0, part.0))) - 2))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 7)
        .background(CurvePalette.soft)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

/// Date d'une ligne à venir, à la place de l'icône.
struct CurveDayTile: View {
    let date: Date

    var body: some View {
        VStack(spacing: -1) {
            Text(date, format: .dateTime.day())
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(CurvePalette.ink)
            Text(CurveDates.monthShort(date).replacingOccurrences(of: ".", with: ""))
                .font(.caption2.weight(.medium))
                .foregroundStyle(CurvePalette.dim)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(width: AppDesign.iconBackgroundSizeSmall)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Changer de profil

/// Glissement horizontal sur les cartes : profil suivant ou précédent. Les rangées qui défilent gardent la priorité.
struct CurveProfileSwipe: UIGestureRecognizerRepresentable {
    /// 1 : profil suivant, -1 : précédent.
    let onSwipe: (Int) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > 2 * abs(velocity.y)
        }

        /// La liste verticale attend de savoir si le geste est horizontal.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let list = other.view as? UIScrollView else { return false }
            return other is UIPanGestureRecognizer && !Self.scrollsSideways(list)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            guard let row = other.view as? UIScrollView else { return false }
            return other is UIPanGestureRecognizer && Self.scrollsSideways(row)
        }

        private static func scrollsSideways(_ view: UIScrollView) -> Bool { view.contentSize.width > view.bounds.width + 1 }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard recognizer.state == .ended else { return }
        let move = recognizer.translation(in: recognizer.view)
        guard abs(move.x) > 60, abs(move.x) > 2 * abs(move.y) else { return }
        onSwipe(move.x < 0 ? 1 : -1)
    }
}

extension ProfileManager {
    /// Profil d'à côté, sans boucler : au bout de la liste, rien ne se passe.
    func switchToNeighbor(_ step: Int) {
        guard let index = profiles.firstIndex(where: { $0.id == activeProfile.id }),
              profiles.indices.contains(index + step) else { return }
        HapticService.selection()
        switchToImmediate(profiles[index + step])
    }
}
