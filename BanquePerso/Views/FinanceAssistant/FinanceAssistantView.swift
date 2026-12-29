import SwiftUI
import SwiftData

struct FinanceAssistantView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    let periodStart: Date
    let periodEnd: Date
    let profileTheme: AccentTheme
    let onClose: () -> Void

    @StateObject private var voice = FinanceAssistantVoiceController()
    @State private var messages: [FinanceAssistantMessage] = []
    @State private var isThinking = false
    @State private var contentVisible = false
    @State private var micPulse = false
    @State private var isPressingToTalk = false
    @State private var waveformActive = false
    /// Catégorie mentionnée en dernier (contexte follow-up).
    @State private var lastCategoryMentioned: String? = nil
    @AppStorage("assistant_autoSpeak") private var autoSpeak = true
    @AppStorage("assistant_voice_id") private var selectedVoiceId: String = ""
    @State private var showVoicePicker = false
    @State private var screen: AssistantScreen = .home
    @State private var conversationIndex: [ConversationRecord] = []

    private enum AssistantScreen { case home, history, conversation }

    private struct ConversationRecord: Codable, Identifiable {
        var id: String { key }
        let key: String
        let date: Date
        let preview: String
        let count: Int
    }

    // MARK: - Quick actions

    private struct QuickActionItem: Identifiable {
        let id: String
        let icon: String
        let title: String
        let subtitle: String
        let question: String
    }

    private var quickActions: [QuickActionItem] { [
        QuickActionItem(id: "food",      icon: "cart.fill",      title: "Alimentation",  subtitle: "Ce trimestre",
                        question: "Combien j'ai depense en alimentation ce trimestre ?"),
        QuickActionItem(id: "transport", icon: "car.fill",       title: "Transport",     subtitle: "Ce mois",
                        question: "Combien j'ai depense en transport ce mois-ci ?"),
        QuickActionItem(id: "bourse",    icon: "chart.line.uptrend.xyaxis", title: "Bourse",        subtitle: "Gains ce mois",
                        question: "Combien j'ai gagne en bourse ce mois-ci ?"),
        QuickActionItem(id: "resto",     icon: "fork.knife",     title: "Restaurants",   subtitle: "Ce trimestre",
                        question: "Combien j'ai depense en restaurants ce trimestre ?"),
    ] }

    // MARK: - Status helpers

    private var assistantStatusLabel: String {
        if voice.isListening { return "Parle maintenant…" }
        if isThinking        { return "Analyse en cours…" }
        return "Prêt"
    }
    private var assistantStatusColor: Color {
        if voice.isListening { return profileTheme.accent }
        if isThinking        { return AppDesign.orange }
        return AppDesign.captionColor
    }

    var body: some View {
        NavigationStack {
            ZStack {
                (isCurve ? CurvePalette.background : profileTheme.background)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    if isCurve {
                        curveHeader
                    } else {
                        assistantHeader
                        Divider().opacity(0.18)
                    }
                    if screen == .history {
                        assistantHistoryList
                    } else {
                        assistantMessages
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if screen != .history {
                    VStack(spacing: 0) {
                        if !isCurve { Divider().opacity(0.18) }
                        assistantControls
                    }
                }
            }
            .opacity(contentVisible ? 1 : 0)
            .offset(y: contentVisible ? 0 : 18)
            .scaleEffect(contentVisible ? 1 : 0.985)
            .onAppear {
                #if DEBUG
                // La demande d'accès au micro cacherait les captures.
                if ScreenshotPage.requested == nil { voice.requestPermissionsIfNeeded() }
                #else
                voice.requestPermissionsIfNeeded()
                #endif
                loadConversationIndex()
                withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                    contentVisible = true
                }
                // Alertes proactives (budgets dépassés)
                let alerts = FinanceAssistantService.proactiveAlerts(
                    periodStart: periodStart, periodEnd: periodEnd, context: context
                )
                if !alerts.isEmpty {
                    let text = alerts.joined(separator: "\n")
                    screen = .conversation
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        withAnimation(AppMotion.easeShort) {
                            messages.append(FinanceAssistantMessage(isUser: false, text: text,
                                suggestions: ["Voir mon budget", "Combien j'ai dépensé ce mois ?"]))
                        }
                    }
                }
            }
            .onDisappear {
                contentVisible = false
            }
        }
    }

    // MARK: - Affichage en courbe

    private var isCurve: Bool { CurveDesign.isActive }

    /// Aplat de couleur dans l'affichage en courbe.
    private func flatOrGradient(_ color: Color, _ end: Color) -> LinearGradient {
        LinearGradient(colors: [color, isCurve ? color : end], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Même en-tête que les autres pages : aplat du thème terminé par une courbe.
    private var curveHeader: some View {
        let tone = CurveTone.month(profileTheme)
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if screen != .home {
                        curveButton("chevron.left", label: "Retour") { withAnimation(AppMotion.easeShort) { screen = .home } }
                    }
                    Spacer(minLength: 0)
                    curveButton("person.wave.2", label: "Choisir la voix") { showVoicePicker = true }
                    curveButton(autoSpeak ? "speaker.wave.2" : "speaker.slash", label: autoSpeak ? "Couper la voix" : "Lire les réponses") {
                        autoSpeak.toggle()
                    }
                    curveButton("xmark", label: "Fermer") {
                        onClose()
                        dismiss()
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(screen == .history ? "Conversations" : "Assistant")
                        .font(CurveFont.title)
                    Text(screen == .history ? "Tes échanges précédents" : assistantStatusLabel)
                        .font(.subheadline.weight(.semibold))
                        .contentTransition(.opacity)
                }
            }
            .foregroundStyle(tone.text)
            .padding(.horizontal, CurvePalette.margin)
            .padding(.top, 18)
            .padding(.bottom, 8)
            .background { tone.fill.ignoresSafeArea(edges: .top) }
            CurveFill(
                heights: CurveVector(CurveSampler.samples([0.5, 0.9, 0.75, 0.2, 0.35, 0.05], softened: false)), top: -1, bottom: 30
            )
            .fill(tone.fill)
            .frame(height: 36)
            .accessibilityHidden(true)
        }
        .sheet(isPresented: $showVoicePicker) {
            VoicePickerView(selectedVoiceId: $selectedVoiceId, accentColor: profileTheme.accent)
        }
    }

    private func curveButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticService.lightTap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.callout.weight(.semibold))
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.16), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var assistantHeader: some View {
        HStack(spacing: 12) {
            // Avatar avec anneau de statut animé
            ZStack {
                Circle()
                    .stroke(assistantStatusColor.opacity(voice.isListening ? 0.45 : 0.0), lineWidth: 2)
                    .frame(width: 42, height: 42)
                    .scaleEffect(voice.isListening && !reduceMotion ? 1.08 : 1.0)
                    .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: voice.isListening)

                Circle()
                    .fill(flatOrGradient(profileTheme.accentFill, profileTheme.accentDark))
                    .frame(width: 36, height: 36)
                    .shadow(color: profileTheme.accent.opacity(0.3), radius: 6, x: 0, y: 3)

                Image(systemName: "waveform")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Assistant vocal")
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                    .foregroundStyle(AppDesign.titleColor)
                Text(screen == .history ? "Historique" : assistantStatusLabel)
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(screen == .history ? AppDesign.captionColor : assistantStatusColor)
                    .animation(.easeInOut(duration: 0.2), value: assistantStatusLabel)
            }

            Spacer(minLength: 8)

            if screen == .history || screen == .conversation {
                Button {
                    HapticService.lightTap()
                    withAnimation(AppMotion.easeShort) { screen = .home }
                } label: {
                    Image(systemName: screen == .history ? "chevron.left" : "house.fill")
                        .font(.system(size: 13, weight: screen == .history ? .bold : .medium))
                        .foregroundStyle(screen == .history ? AppDesign.captionColor : profileTheme.accent)
                        .frame(width: 30, height: 30)
                        .background(AppDesign.cardBackground)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }

            // Sélection de voix
            Button {
                HapticService.lightTap()
                showVoicePicker = true
            } label: {
                Image(systemName: "person.wave.2.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selectedVoiceId.isEmpty ? AppDesign.captionColor : profileTheme.accent)
                    .frame(width: 30, height: 30)
                    .background(AppDesign.cardBackground)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showVoicePicker) {
                VoicePickerView(selectedVoiceId: $selectedVoiceId, accentColor: profileTheme.accent)
            }

            // Toggle lecture automatique
            Button {
                HapticService.lightTap()
                autoSpeak.toggle()
            } label: {
                Image(systemName: autoSpeak ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(autoSpeak ? profileTheme.accent : AppDesign.captionColor)
                    .frame(width: 30, height: 30)
                    .background(AppDesign.cardBackground)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            Button {
                onClose()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppDesign.captionColor)
                    .frame(width: 30, height: 30)
                    .background(AppDesign.cardBackground)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var assistantMessages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if screen == .home {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 6) {
                                Image(systemName: "bolt.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(profileTheme.accent)
                                Text("Actions rapides")
                                    .font(.system(.caption, design: .rounded).weight(.semibold))
                                    .foregroundStyle(AppDesign.captionColor)
                            }

                            LazyVGrid(
                                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                                spacing: 12
                            ) {
                                ForEach(quickActions) { action in
                                    quickActionCard(action)
                                }
                            }

                            if !conversationIndex.isEmpty {
                                Button {
                                    HapticService.lightTap()
                                    withAnimation(AppMotion.easeShort) { screen = .history }
                                } label: {
                                    HStack {
                                        Image(systemName: "bubble.left.and.bubble.right.fill")
                                            .font(.caption.weight(.semibold))
                                        Text("Reprendre la conversation")
                                            .font(.system(.caption, design: .rounded).weight(.semibold))
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.bold))
                                    }
                                    .foregroundStyle(profileTheme.accent)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(profileTheme.accent.opacity(0.10))
                                    .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if screen == .conversation {
                        ForEach(messages) { message in
                            messageBubble(message)
                                .id(message.id)
                                .transition(
                                    .asymmetric(
                                        insertion: .move(edge: message.isUser ? .trailing : .leading)
                                            .combined(with: .opacity),
                                        removal: .opacity
                                    )
                                )
                        }
                    }

                    if screen == .conversation && isThinking {
                        HStack {
                            ProgressView()
                                .controlSize(.small)
                            Text("Analyse en cours…")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                .fill(AppDesign.cardBackground)
                        )
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .onChange(of: messages.count) { _, _ in
                if let lastId = messages.last?.id {
                    withAnimation(AppMotion.easeShort) {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
        }
    }

    private var assistantControls: some View {
        VStack(spacing: 12) {

            // Alertes permission / qualité voix
            if let message = voice.permissionMessage {
                alertBanner(icon: "exclamationmark.triangle.fill", text: message, color: AppDesign.orange)
            }
            if let hint = voice.voiceQualityHint {
                alertBanner(icon: "speaker.slash.fill", text: hint, color: profileTheme.accent.opacity(0.8))
            }

            // Waveform + transcript pendant l'écoute
            if voice.isListening || !voice.transcript.isEmpty {
                VStack(spacing: 8) {
                    if voice.isListening {
                        AssistantWaveformView(
                            accentColor: profileTheme.accent,
                            isActive: voice.isListening,
                            reduceMotion: reduceMotion
                        )
                        .frame(height: 40)
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    }
                    if !voice.transcript.isEmpty || voice.isListening {
                        Text(voice.transcript.isEmpty ? "Parle maintenant…" : voice.transcript)
                            .font(.system(.caption, design: .rounded))
                            .foregroundStyle(AppDesign.captionColor)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .multilineTextAlignment(.center)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 8)
            }

            // Bouton micro principal
            VStack(spacing: 10) {
                Button { } label: {
                    ZStack {
                        // Halo animé (idle uniquement)
                        if !voice.isListening {
                            Circle()
                                .stroke(profileTheme.accent.opacity(0.18), lineWidth: 1.5)
                                .frame(width: 92, height: 92)
                                .scaleEffect(reduceMotion ? 1 : (micPulse ? 1.14 : 0.96))
                                .opacity(reduceMotion ? 0 : (micPulse ? 0.9 : 0.4))
                        }
                        // Anneau d'écoute pulsé (couleur négative du thème)
                        if voice.isListening {
                            Circle()
                                .stroke(AppDesign.brickRed.opacity(0.35), lineWidth: 2)
                                .frame(width: 90, height: 90)
                                .scaleEffect(micPulse ? 1.12 : 1.0)
                                .animation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true), value: micPulse)
                        }
                        // Corps du bouton
                        Circle()
                            .fill(voice.isListening
                                ? flatOrGradient(AppDesign.brickRed, AppDesign.brickRedDeep)
                                : flatOrGradient(profileTheme.accentFill, profileTheme.accentDark))
                            .frame(width: 80, height: 80)
                            .shadow(
                                color: (voice.isListening ? AppDesign.brickRed : profileTheme.accent).opacity(0.35),
                                radius: isPressingToTalk ? 6 : 14,
                                x: 0, y: isPressingToTalk ? 2 : 6
                            )
                        // Icône
                        Image(systemName: voice.isListening ? "stop.fill" : "mic.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(.white)
                            .scaleEffect(isPressingToTalk ? 0.88 : 1.0)
                    }
                    .scaleEffect(isPressingToTalk ? 0.93 : 1.0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.65), value: isPressingToTalk)
                    .contentShape(Circle())
                }
                .frame(width: 96, height: 96)
                .buttonStyle(.plain)
                .accessibilityLabel("Parler à l'assistant")
                .accessibilityHint("Maintenez appuyé pour parler, relâchez pour envoyer")
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !isPressingToTalk else { return }
                            isPressingToTalk = true
                            HapticService.mediumTap()
                            voice.beginListening()
                        }
                        .onEnded { _ in
                            guard isPressingToTalk else { return }
                            isPressingToTalk = false
                            voice.endListening { spoken in
                                send(question: spoken)
                            }
                        }
                )
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                        micPulse = true
                    }
                }

                Text(voice.isListening ? "Relâchez pour envoyer" : "Maintenir pour parler")
                    .font(.system(.caption, design: .rounded).weight(.medium))
                    .foregroundStyle(voice.isListening ? profileTheme.accent : AppDesign.captionColor)
                    .animation(.easeInOut(duration: 0.2), value: voice.isListening)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private func alertBanner(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
            Text(text)
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private func quickActionCard(_ action: QuickActionItem) -> some View {
        Button {
            HapticService.lightTap()
            send(question: action.question)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    Circle()
                        .fill(profileTheme.accent.opacity(0.12))
                        .frame(width: 36, height: 36)
                    Image(systemName: action.icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(profileTheme.accent)
                }
                Spacer()
                VStack(alignment: .leading, spacing: 3) {
                    Text(action.title)
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .foregroundStyle(AppDesign.titleColor)
                    Text(action.subtitle)
                        .font(.caption2)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: isCurve ? AppDesign.cardCornerRadius : AppDesign.mediumCornerRadius)
                    .fill(isCurve ? CurvePalette.card : AppDesign.cardBackground)
                    .shadow(color: .black.opacity(isCurve ? 0 : 0.05), radius: 8, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                    .stroke(profileTheme.accent.opacity(isCurve ? 0 : 0.1), lineWidth: 1)
            )
        }
        .buttonStyle(CardPressStyle())
    }

    private func messageBubble(_ message: FinanceAssistantMessage) -> some View {
        HStack {
            if message.isUser { Spacer(minLength: 16) }

            VStack(alignment: message.isUser ? .trailing : .leading, spacing: 6) {
                if message.isUser {
                    Text(message.text)
                        .font(.subheadline)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                .fill(flatOrGradient(profileTheme.accentFill, profileTheme.accentDark))
                        )
                } else {
                    Text(message.text)
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.bodyColor)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                .fill(AppDesign.cardBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                        .stroke(profileTheme.accent.opacity(isCurve ? 0 : 0.14), lineWidth: 1)
                                )
                        )
                }

                if let drilldown = message.drilldown {
                    NavigationLink {
                        CategoryPeriodDetailView(
                            periodStart: drilldown.periodStart,
                            periodEnd: drilldown.periodEnd,
                            category: drilldown.category,
                            transactions: drilldown.transactions
                        )
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "list.bullet")
                                .font(.caption2)
                            Text("Voir les transactions")
                                .font(.caption)
                        }
                        .foregroundStyle(profileTheme.accent.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                }

                // Mini sparkline inline avec labels de période
                if let values = message.sparklineValues, values.count >= 2 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tendance")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppDesign.captionColor)
                        MiniSparklineView(
                            values: values,
                            labels: message.sparklineLabels,
                            accentColor: profileTheme.accent
                        )
                        .frame(height: 36)
                    }
                    .padding(.top, 4)
                }

                // Rich content (nouveaux intents)
                if let rich = message.richContent {
                    AssistantRichContentView(content: rich, accentColor: profileTheme.accent)
                        .padding(.top, 6)
                }

                // Suggestions de suivi
                if !message.isUser && !message.suggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(message.suggestions, id: \.self) { suggestion in
                            Button {
                                HapticService.lightTap()
                                send(question: suggestion)
                            } label: {
                                HStack(spacing: 6) {
                                    Text(suggestion)
                                        .font(.caption)
                                        .foregroundStyle(profileTheme.accent)
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.up.left")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(profileTheme.accent.opacity(0.6))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                        .fill(profileTheme.accent.opacity(0.08))
                                        .overlay(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                            .stroke(profileTheme.accent.opacity(isCurve ? 0 : 0.18), lineWidth: 1))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 4)
                }
            }

            if !message.isUser { Spacer(minLength: 16) }
        }
        .frame(maxWidth: .infinity, alignment: message.isUser ? .trailing : .leading)
    }

    private func send(question: String) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }

        screen = .conversation
        withAnimation(AppMotion.easeShort) {
            messages.append(FinanceAssistantMessage(isUser: true, text: question))
        }
        HapticService.selection()
        isThinking = true
        saveHistory()

        Task { @MainActor in
            let reply = FinanceAssistantService.reply(
                for: question, periodStart: periodStart, periodEnd: periodEnd,
                context: context, lastCategory: lastCategoryMentioned
            )
            // Mémorise la catégorie pour les questions de suivi
            if case .spendByCategory(let q, _) = FinanceAssistantParser.parse(
                question: question, periodStart: periodStart, periodEnd: periodEnd
            ) {
                lastCategoryMentioned = q
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                withAnimation(AppMotion.easeShort) {
                    isThinking = false
                    messages.append(FinanceAssistantMessage(
                        isUser: false, text: reply.answer, drilldown: reply.drilldown,
                        suggestions: reply.suggestions,
                        sparklineValues: reply.sparklineValues,
                        sparklineLabels: reply.sparklineLabels,
                        richContent: reply.richContent
                    ))
                }
                HapticService.mediumTap()
                if autoSpeak { voice.speak(reply.answer) }
                saveHistory()
            }
        }
    }

    // MARK: - Historique UserDefaults

    private var historyKey: String { "assistant_history_\(periodStart.timeIntervalSince1970)" }
    private let indexKey = "assistant_conversations_index"

    private struct PersistedMessage: Codable {
        let isUser: Bool; let text: String
    }

    private func saveHistory() {
        guard !messages.isEmpty else { return }
        let recent = messages.suffix(30).map { PersistedMessage(isUser: $0.isUser, text: $0.text) }
        if let data = try? JSONEncoder().encode(recent) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
        updateConversationIndex()
    }

    private func loadConversationIndex() {
        guard let data = UserDefaults.standard.data(forKey: indexKey),
              let records = try? JSONDecoder().decode([ConversationRecord].self, from: data)
        else { return }
        conversationIndex = records.sorted { $0.date > $1.date }
    }

    private func updateConversationIndex() {
        let preview = messages.first(where: { $0.isUser })?.text
            ?? messages.first?.text
            ?? ""
        let record = ConversationRecord(
            key: historyKey,
            date: periodStart,
            preview: preview,
            count: messages.count
        )
        var records = conversationIndex
        records.removeAll { $0.key == historyKey }
        records.append(record)
        conversationIndex = records.sorted { $0.date > $1.date }
        if let data = try? JSONEncoder().encode(conversationIndex) {
            UserDefaults.standard.set(data, forKey: indexKey)
        }
    }

    private func loadConversation(key: String) {
        guard let data = UserDefaults.standard.data(forKey: key),
              let persisted = try? JSONDecoder().decode([PersistedMessage].self, from: data),
              !persisted.isEmpty else { return }
        let loaded = persisted.map { FinanceAssistantMessage(isUser: $0.isUser, text: $0.text) }
        withAnimation(AppMotion.easeShort) {
            messages = loaded
            screen = .conversation
        }
    }

    private func deleteConversation(_ record: ConversationRecord) {
        UserDefaults.standard.removeObject(forKey: record.key)
        conversationIndex.removeAll { $0.key == record.key }
        if let data = try? JSONEncoder().encode(conversationIndex) {
            UserDefaults.standard.set(data, forKey: indexKey)
        }
        if record.key == historyKey {
            withAnimation(AppMotion.easeShort) { messages = [] }
        }
        if conversationIndex.isEmpty {
            withAnimation(AppMotion.easeShort) { screen = .home }
        }
    }

    // MARK: - Liste des conversations

    private var assistantHistoryList: some View {
        List {
            ForEach(conversationIndex) { record in
                Button {
                    HapticService.lightTap()
                    loadConversation(key: record.key)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(record.date, style: .date)
                                .font(.system(.callout, design: .rounded).weight(.semibold))
                                .foregroundStyle(AppDesign.titleColor)
                            Spacer()
                            Text("\(record.count) messages")
                                .font(.caption2)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                        Text(record.preview)
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor)
                            .lineLimit(2)
                    }
                    .padding(.vertical, 2)
                }
                .appRowBackground()
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        deleteConversation(record)
                    } label: {
                        Label("Supprimer", systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(isCurve ? CurvePalette.background : profileTheme.background)
    }
}

