import SwiftUI

struct DashboardSkeletonView: View {
    let dashTheme: AccentTheme

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(.white.opacity(0.3))
                        .frame(width: 140, height: 20)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
                Spacer(minLength: 4)
                VStack(spacing: 8) {
                    Text("SOLDE BANCAIRE")
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(AppDesign.onAccentSecondary)
                        .tracking(AppTypography.metricLabelTracking)
                    ShimmerRectangle(cornerRadius: AppDesign.compactCornerRadius, height: 46)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 20)
                }
                .padding(.vertical, 10)
                Spacer(minLength: 4)
                HStack {
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius).fill(.white.opacity(0.3)).frame(width: 110, height: 14)
                    Spacer()
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius).fill(.white.opacity(0.3)).frame(width: 80, height: 18)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 20)
                RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                    .fill(.white.opacity(0.3))
                    .frame(width: 100, height: 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 14)
            }
            .frame(maxWidth: .infinity, minHeight: 156, alignment: .center)
            .background(
                RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                    .fill(
                        LinearGradient(
                            colors: [dashTheme.accentFill, dashTheme.accentDark],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .cardShadow()

            HStack(spacing: 12) {
                skeletonCard
                skeletonCard
            }

            VStack(spacing: 0) {
                HStack {
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius).fill(AppDesign.captionColor.opacity(0.2)).frame(width: 140, height: 14)
                    Spacer()
                }
                .padding(AppDesign.cardPadding)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCard()

            VStack(spacing: 0) {
                skeletonActionRow(showChevron: false)
                Divider().padding(.leading, 56)
                skeletonActionRow(showChevron: false)
                Divider().padding(.leading, 56)
                skeletonActionRow(showChevron: false)
            }
            .padding(.vertical, 4)
            .appCard()

            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                    .fill(AppDesign.captionColor.opacity(0.12))
                    .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius).fill(AppDesign.captionColor.opacity(0.2)).frame(width: 100, height: 14)
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius).fill(AppDesign.captionColor.opacity(0.15)).frame(width: 160, height: 12)
                }
                Spacer()
            }
            .padding(AppDesign.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCard()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    private func skeletonActionRow(showChevron: Bool = true) -> some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                .fill(AppDesign.captionColor.opacity(0.12))
                .frame(width: 38, height: 38)
            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius).fill(AppDesign.captionColor.opacity(0.2)).frame(width: 140, height: 14)
            Spacer()
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppDesign.captionColor.opacity(0.3))
            }
        }
        .padding(.horizontal, AppDesign.cardPadding)
        .padding(.vertical, 12)
    }

    private var skeletonCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(AppDesign.captionColor.opacity(0.2)).frame(width: 36, height: 36)
                RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius).fill(AppDesign.captionColor.opacity(0.2)).frame(width: 60, height: 14)
            }
            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius).fill(AppDesign.captionColor.opacity(0.15)).frame(height: 28)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppDesign.cardPadding)
        .appCard()
    }
}
