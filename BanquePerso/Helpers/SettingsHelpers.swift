import SwiftUI

// MARK: - Helpers visuels partagés par les écrans Paramètres

/// Icône carrée colorée (30×30) utilisée dans les lignes de réglages.
@ViewBuilder
func settingIcon(_ systemName: String, color: Color) -> some View {
    if CurveDesign.isActive {
        // Même pastille que les lignes d'opérations.
        Image(systemName: systemName)
            .font(.system(size: AppTypography.iconSizeSmall, weight: .medium))
            .foregroundStyle(color)
            .frame(width: AppDesign.iconBackgroundSize, height: AppDesign.iconBackgroundSize)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius))
    } else {
        ZStack {
            RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius)
                .fill(color)
                .frame(width: 30, height: 30)
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
        }
    }
}

/// En-tête de section normalisé pour les réglages.
@ViewBuilder
func settingsSectionHeader(_ title: String) -> some View {
    if CurveDesign.isActive {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .textCase(nil)
            .foregroundStyle(CurvePalette.dim)
    } else {
        Text(title)
            .font(.footnote)
            .fontWeight(.semibold)
            .textCase(.uppercase)
            .foregroundStyle(AppDesign.captionColor)
    }
}

/// Badge de connexion (pastille colorée + libellé).
@ViewBuilder
func connectionBadge(connected: Bool, healthy: Bool) -> some View {
    HStack(spacing: 5) {
        Circle()
            .fill(connected ? (healthy ? AppDesign.emerald : AppDesign.orange) : AppDesign.rose)
            .frame(width: 8, height: 8)
        Text(connected ? (healthy ? "Connect\u{00E9}" : "Erreur") : "D\u{00E9}connect\u{00E9}")
            .font(.caption2)
            .foregroundStyle(connected ? (healthy ? AppDesign.emerald : AppDesign.orange) : AppDesign.rose)
    }
}
