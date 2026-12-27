import SwiftUI
import FoundationModels

private enum FoundationModelAvailability {
    case unknown
    case available
    case unavailable
}

/// L'assistant a besoin d'Apple Intelligence sur l'appareil.
enum FinanceAssistantAvailability {
    @MainActor
    static func check() async -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        do {
            let session = LanguageModelSession(instructions: "Réponds uniquement par OK.")
            let response = try await session.respond(to: "OK")
            return !response.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } catch {
            return false
        }
    }
}

struct DashboardFloatingButton: View {
    let dashTheme: AccentTheme
    let profile: UserProfile
    @Binding var showFinanceAssistant: Bool

    @State private var fabPulse = false
    @State private var fabPressed = false
    @State private var foundationModelAvailability: FoundationModelAvailability = .unknown
    @State private var showFoundationModelRequiredAlert = false

    var body: some View {
        Button {
            guard profile.showFinanceAssistant else { return }
            Task { @MainActor in
                let available = await verifyFoundationModelAvailabilityIfNeeded()
                if available {
                    HapticService.selection()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { fabPressed = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        fabPressed = false
                        showFinanceAssistant = true
                    }
                } else {
                    HapticService.error()
                    showFoundationModelRequiredAlert = true
                }
            }
        } label: {
            ZStack {
                Circle()
                    .fill(dashTheme.accent.opacity(0.18))
                    .frame(width: 60, height: 60)
                    .scaleEffect(fabPulse ? 1.08 : 0.92)
                    .opacity(fabPulse ? 1.0 : 0.65)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [dashTheme.accentFill, dashTheme.accentDark],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 52, height: 52)
                    .shadow(color: dashTheme.accent.opacity(0.35), radius: 10, x: 0, y: 5)

                    Image(systemName: foundationModelAvailability == .unavailable ? "lock.fill" : "waveform")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .scaleEffect(fabPressed ? 0.94 : 1.0)
            .animation(AppMotion.easeShort, value: fabPressed)
        }
        .padding(16)
        .padding(.trailing, 2)
        .padding(.bottom, 88)
        .ignoresSafeArea(.keyboard)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in fabPressed = true }
                .onEnded { _ in fabPressed = false }
        )
        .onAppear {
            withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
                fabPulse = true
            }
            Task { @MainActor in
                _ = await verifyFoundationModelAvailabilityIfNeeded()
            }
        }
        .alert("Assistant indisponible", isPresented: $showFoundationModelRequiredAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("L'assistant nécessite Apple Intelligence (Foundation Model) sur cet appareil.")
        }
    }

    @MainActor
    private func verifyFoundationModelAvailabilityIfNeeded() async -> Bool {
        switch foundationModelAvailability {
        case .available:
            return true
        case .unavailable:
            return false
        case .unknown:
            let ok = await FinanceAssistantAvailability.check()
            foundationModelAvailability = ok ? .available : .unavailable
            return ok
        }
    }
}
