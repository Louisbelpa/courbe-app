import SwiftUI

/// État vide réutilisable avec icône, titre et sous-titre optionnel.
struct EmptyStateView: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var iconColor: Color = AppDesign.captionColor

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundStyle(iconColor)
            Text(title)
                .font(.headline)
                .foregroundStyle(AppDesign.titleColor)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}
