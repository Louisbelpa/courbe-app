import SwiftUI

struct LockScreenView: View {
    @ObservedObject var lockManager: AppLockManager

    var body: some View {
        ZStack {
            AppDesign.background.ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(AppDesign.accent.opacity(0.12))
                            .frame(width: 96, height: 96)
                        Image(systemName: "lock.fill")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(AppDesign.accent)
                    }

                    VStack(spacing: 6) {
                        Text("Ma banque")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(AppDesign.titleColor)
                        Text("Déverrouillez pour continuer")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }

                Spacer()

                Button {
                    Task { await lockManager.authenticate() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: lockManager.biometricSystemImage)
                            .font(.system(size: 18))
                        Text("Déverrouiller")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(AppDesign.accentGradient)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                }
                .padding(.horizontal, AppDesign.horizontalPadding)
                .padding(.bottom, 48)
                .accessibilityLabel("Déverrouiller l’application")
                .accessibilityHint("Déverrouillez l’accès à vos données financières via Face ID / Touch ID.")
            }
        }
        .task {
            // Déclenche l'authentification biométrique dès l'apparition de l'écran de verrouillage
            await lockManager.authenticate()
        }
    }
}
