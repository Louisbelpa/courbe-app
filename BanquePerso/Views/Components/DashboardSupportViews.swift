import SwiftUI

struct WhiteSpinner: View {
    @State private var isAnimating = false
    var body: some View {
        Circle()
            .trim(from: 0.2, to: 1)
            .stroke(Color.white, lineWidth: 2)
            .frame(width: 12, height: 12)
            .rotationEffect(.degrees(isAnimating ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: isAnimating)
            .onAppear { isAnimating = true }
            .onDisappear {
                withAnimation(.default) { isAnimating = false }
            }
    }
}

struct ShimmerRectangle: View {
    var cornerRadius: CGFloat = AppDesign.mediumCornerRadius
    var height: CGFloat = 16
    @State private var shimmerOffset: CGFloat = -200

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Color.gray.opacity(0.15))
            .frame(height: height)
            .overlay(
                GeometryReader { geo in
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0),
                            Color.white.opacity(0.25),
                            Color.white.opacity(0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 120)
                    .offset(x: shimmerOffset)
                    .onAppear {
                        withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                            shimmerOffset = geo.size.width + 120
                        }
                    }
                    .onDisappear {
                        withAnimation(.default) { shimmerOffset = -200 }
                    }
                }
                .clipped()
            )
    }
}

struct SavingsGoalRowView: View {
    @Environment(\.dashboardAccentTheme) private var dashboardAccentTheme

    private var rowTheme: AccentTheme {
        dashboardAccentTheme ?? ThemeStore.current
    }

    private var accent: Color { rowTheme.accent }

    let percent: Int
    let savingsThisPeriod: Double
    let goalAmount: Double
    let achieved: Bool
    let maskAmounts: Bool
    let color: Color
    let masked: (Double) -> String

    private var rawRatio: Double {
        guard goalAmount > 0 else { return 0 }
        return savingsThisPeriod / goalAmount
    }

    private var progress: Double {
        min(max(rawRatio, 0), 1.0)
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                    .fill(color.opacity(0.12))
                    .frame(width: 38, height: 38)
                Image(systemName: achieved ? "target" : "scope")
                    .font(.system(size: AppTypography.iconSizeSmall, weight: .medium))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Objectif d'épargne")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.bodyColor)
                    Spacer()
                    Text("\(masked(savingsThisPeriod)) / \(masked(goalAmount))")
                        .font(.caption)
                        .foregroundStyle(achieved ? accent : AppDesign.captionColor)
                        .blur(radius: maskAmounts ? 12 : 0)
                }
                GeometryReader { geo in
                    let barWidth = min(geo.size.width * progress, geo.size.width)
                    let labelX = max(0, min(geo.size.width - 34, barWidth - 18))
                    VStack(alignment: .leading, spacing: 4) {
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                .fill(color.opacity(0.10))
                                .frame(height: 6)
                            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                .fill(color)
                                .frame(width: barWidth, height: 6)
                        }
                        Text("\(Int(round(rawRatio * 100)))%")
                            .font(.caption2)
                            .fontWeight(.semibold)
                            .foregroundStyle(achieved ? accent : AppDesign.captionColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .offset(x: labelX)
                    }
                }
                .frame(height: 20)
            }
        }
        .padding(.horizontal, AppDesign.cardPadding)
        .padding(.vertical, 12)
    }
}

/// Gabarit pour « Solde après charges » : même échelle typo que le montant réel, teinte `accent`, pulsation d’opacité discrète (sans shimmer).
struct ProjectedBalanceAmountSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let accent: Color

    @State private var breathe: CGFloat = 0

    private let cornerRadius: CGFloat = AppDesign.iconCornerRadius
    /// Largeur indicative (montant court), sans occuper toute la ligne.
    private let pillWidth: CGFloat = 94

    private var fillOpacity: CGFloat {
        guard !reduceMotion else { return 1 }
        return 0.86 + 0.14 * breathe
    }

    var body: some View {
        Text(verbatim: "\u{00a0}")
            .font(AppTypography.sectionTotal)
            .fontWeight(.bold)
            .foregroundStyle(.clear)
            .lineLimit(1)
            .minimumScaleFactor(1)
            .frame(width: pillWidth)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                accent.opacity(0.15),
                                accent.opacity(0.25)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .opacity(Double(fillOpacity))
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(accent.opacity(0.2), lineWidth: 0.5)
            }
            .onAppear {
                guard !reduceMotion else { return }
                breathe = 0
                withAnimation(AppMotion.skeletonBreathe) {
                    breathe = 1
                }
            }
            .onDisappear {
                withAnimation(.default) {
                    breathe = 0
                }
            }
    }
}
