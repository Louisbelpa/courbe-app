import SwiftUI
import Speech
import AVFoundation
#if canImport(FoundationModels)
import FoundationModels
#endif

@MainActor
final class FinanceAssistantVoiceController: NSObject, ObservableObject, @preconcurrency AVSpeechSynthesizerDelegate {
    @Published var isListening = false
    @Published var transcript = ""
    @Published var isSpeechAuthorized = false
    @Published var isMicAuthorized = false
    @Published var permissionMessage: String?
    @Published var voiceQualityHint: String?
    private var selectedVoiceIsCompact = false

    private let audioEngine = AVAudioEngine()
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "fr_FR"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        // Utilise la session de l'app pour pouvoir configurer .playback avant la synthèse
        // et obtenir la même qualité audio que l'aperçu voix dans les Réglages iPhone.
        synthesizer.usesApplicationAudioSession = true
        synthesizer.delegate = self
    }

    // Restaure la session micro après la synthèse vocale.
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    var canUseVoice: Bool { isSpeechAuthorized && isMicAuthorized }

    func requestPermissionsIfNeeded() {
        guard !isSpeechAuthorized || !isMicAuthorized else { return }

        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor in
                self?.isSpeechAuthorized = (status == .authorized)
                self?.updatePermissionMessage()
            }
        }

        AVAudioApplication.requestRecordPermission(completionHandler: { [weak self] allowed in
            Task { @MainActor in
                self?.isMicAuthorized = allowed
                self?.updatePermissionMessage()
            }
        })
    }

    func toggleListening(onFinalText: @escaping (String) -> Void) {
        if isListening {
            stopListening()
            let final = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            transcript = ""
            if !final.isEmpty {
                onFinalText(final)
            }
            return
        }

        startListening()
    }

    func beginListening() {
        guard !isListening else { return }
        startListening()
    }

    func endListening(onFinalText: @escaping (String) -> Void) {
        guard isListening else { return }
        stopListening()
        let final = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        transcript = ""
        if !final.isEmpty {
            onFinalText(final)
        }
    }

    /// Point d'entrée principal. Sur iOS 26+ utilise Foundation Models pour reformuler
    /// en français oral avant la synthèse ; sur iOS plus ancien passe directement au TTS.
    func speak(_ text: String) {
        guard !text.isEmpty else { return }
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }

        Task { @MainActor in
            if #available(iOS 26.0, *) {
                // FM reformule déjà les montants/% en français oral → on passe le flag
                // pour que prepareTextForSpeech ne refasse pas le spellOut.
                let spoken = (try? await rephrasedForSpeech(text)) ?? text
                performSpeak(spoken, alreadyReformulated: true)
            } else {
                performSpeak(text, alreadyReformulated: false)
            }
        }
    }

    // MARK: - Synthèse vocale

    /// Adapte le texte affiché (montants, listes) pour une lecture orale plus fluide en français.
    /// `skipSpellOut` = true quand Foundation Models a déjà reformulé les montants.
    private func prepareTextForSpeech(_ raw: String, skipSpellOut: Bool = false) -> String {
        var s = raw
        // Espaces insécables → espace normal
        s = s.replacingOccurrences(of: "\u{00a0}", with: " ")
        s = s.replacingOccurrences(of: "\u{202f}", with: " ")
        // Listes/sauts de ligne → ponctuation naturelle
        s = s.replacingOccurrences(of: "\n\n", with: ". ")
        s = s.replacingOccurrences(of: "\n", with: ". ")
        s = s.replacingOccurrences(of: " / ", with: " sur ")
        if !skipSpellOut {
            // Symboles → mots, puis spellOut des montants (non-FM uniquement)
            s = s.replacingOccurrences(of: "€", with: " euros")
            s = spellOutEuroAmounts(in: s)
        }
        // Toujours convertir % et épeler les décimaux : FM peut produire "9,5 pour cent"
        // que le TTS lit "quatre-vingt-quinze" si les chiffres ne sont pas épelés.
        s = s.replacingOccurrences(of: "%", with: " pour cent")
        s = spellOutPercentageAmounts(in: s)
        while s.contains("  ") {
            s = s.replacingOccurrences(of: "  ", with: " ")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Remplace « 1 234,56 euros » par une forme épelée (évite la lecture chiffre par chiffre).
    private func spellOutEuroAmounts(in text: String) -> String {
        let pattern = "([+\\u{2212}\\u{2013}-]?)\\s*(\\d[\\d ]*),(\\d{2})\\s+euros"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let matches = regex.matches(in: text, options: [], range: fullRange)
        guard !matches.isEmpty else { return text }

        var result = ""
        var cursor = 0
        for m in matches {
            let rAll = m.range(at: 0)
            if rAll.location > cursor {
                result += ns.substring(with: NSRange(location: cursor, length: rAll.location - cursor))
            }
            let signChar = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : ""
            let eurosDigits = ns.substring(with: m.range(at: 2)).replacingOccurrences(of: " ", with: "")
            let centsDigits = ns.substring(with: m.range(at: 3))
            guard let eurosInt = Int(eurosDigits), let centsInt = Int(centsDigits) else {
                result += ns.substring(with: rAll)
                cursor = rAll.location + rAll.length
                continue
            }
            var mult = 1.0
            var prefixPlus = false
            switch signChar {
            case "+": prefixPlus = true
            case "-", "\u{2212}", "\u{2013}": mult = -1
            default: break
            }
            let value = mult * (Double(eurosInt) + Double(min(max(centsInt, 0), 99)) / 100)
            var spoken = spokenFrenchEuros(value)
            if prefixPlus, value >= 0 { spoken = "plus " + spoken }
            result += spoken
            cursor = rAll.location + rAll.length
        }
        if cursor < ns.length {
            result += ns.substring(from: cursor)
        }
        return result
    }

    private func spokenFrenchEuros(_ amount: Double) -> String {
        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "fr_FR")
        nf.numberStyle = .spellOut
        let negative = amount < 0
        let absVal = abs(amount)
        let totalCents = min(Int.max / 4, max(0, Int((absVal * 100).rounded())))
        let euros = totalCents / 100
        let cents = totalCents % 100
        let euroWord = nf.string(from: NSNumber(value: euros)) ?? "\(euros)"
        let core: String
        if cents == 0 {
            core = "\(euroWord) euros"
        } else if cents == 1 {
            core = "\(euroWord) euros et un centime"
        } else {
            let cWord = nf.string(from: NSNumber(value: cents)) ?? "\(cents)"
            core = "\(euroWord) euros et \(cWord) centimes"
        }
        return negative ? "moins \(core)" : core
    }

    /// « 5,2 pour cent » ou « 5.2 pour cent » → forme épelée (évite que le TTS lise "52 pour cent").
    /// Toujours exécutée, même après reformulation Foundation Models.
    private func spellOutPercentageAmounts(in text: String) -> String {
        // Accepte virgule ou point comme séparateur décimal.
        let pattern = "(\\d+)[,\\.](\\d+)\\s+pour cent"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let matches = regex.matches(in: text, options: [], range: fullRange)
        guard !matches.isEmpty else { return text }

        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "fr_FR")
        nf.numberStyle = .spellOut

        var result = ""
        var cursor = 0
        for m in matches {
            let rAll = m.range(at: 0)
            if rAll.location > cursor {
                result += ns.substring(with: NSRange(location: cursor, length: rAll.location - cursor))
            }
            let intPart = ns.substring(with: m.range(at: 1))
            let fracPart = ns.substring(with: m.range(at: 2))
            guard let a = Int(intPart), let b = Int(fracPart) else {
                result += ns.substring(with: rAll)
                cursor = rAll.location + rAll.length
                continue
            }
            let wA = nf.string(from: NSNumber(value: a)) ?? intPart
            let wB = nf.string(from: NSNumber(value: b)) ?? fracPart
            result += "\(wA) virgule \(wB) pour cent"
            cursor = rAll.location + rAll.length
        }
        if cursor < ns.length {
            result += ns.substring(from: cursor)
        }
        return result
    }

    private func performSpeak(_ text: String, alreadyReformulated: Bool = false) {
        let prepared = prepareTextForSpeech(text, skipSpellOut: alreadyReformulated)
        guard !prepared.isEmpty else { return }

        // .spokenAudio optimise le pipeline audio pour la parole (même chemin que Réglages/Podcasts).
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? audioSession.setActive(true)

        let selectedVoice = preferredFrenchVoice()
        let utterance = AVSpeechUtterance(string: prepared)
        // Toujours assigner la voix explicitement — nil laisse le système choisir de façon imprévisible.
        utterance.voice = selectedVoice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        utterance.prefersAssistiveTechnologySettings = false
        synthesizer.speak(utterance)
    }

    // MARK: - Foundation Models (iOS 26+)

    /// Reformule la réponse en français oral naturel via le modèle on-device (iOS 26+).
    /// Le ton vise un conseiller financier de luxe : calme, précis, chaleureux.
    @available(iOS 26.0, *)
    private func rephrasedForSpeech(_ text: String) async throws -> String {
#if canImport(FoundationModels)
        let systemPrompt = """
Tu prépares un texte financier pour être lu à voix haute en français. \
Transforme-le en langage oral naturel et fluide, comme si tu l'expliquais à voix haute à quelqu'un.

Règles strictes :
- Écris "euros" à la place de "€", "pour cent" à la place de "%", "plus" à la place de "+"
- Développe les abréviations : "janv." → "janvier", "déc." → "décembre", etc.
- Remplace les listes par des phrases enchaînées avec "et" ou "puis"
- Phrases courtes, maximum une idée par phrase
- Ton calme et direct, sans formules de politesse ("Voici", "Bien sûr", etc.)
- N'utilise jamais la première personne du singulier pour l'interlocuteur virtuel : pas de « je », « j'ai », « mon assistant ». Privilégie le tutoiement du destinataire (« tu », « ton ») ou des formulations neutres (« aucun », « total »).
- Ne produis que le texte reformulé, sans explication ni balise
"""
        let session = LanguageModelSession(instructions: systemPrompt)
        let response = try await session.respond(to: text)
        let content = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
        return content.isEmpty ? text : content
#else
        return text
#endif
    }

    // MARK: - Sélection de voix

    private func preferredFrenchVoice() -> AVSpeechSynthesisVoice? {
        // Voix choisie manuellement dans les réglages de l'assistant.
        if let savedId = UserDefaults.standard.string(forKey: "assistant_voice_id"),
           !savedId.isEmpty,
           let savedVoice = AVSpeechSynthesisVoice(identifier: savedId) {
            selectedVoiceIsCompact = savedId.localizedCaseInsensitiveContains("compact")
            voiceQualityHint = selectedVoiceIsCompact
                ? "Pour une voix naturelle : Réglages > Accessibilité > Contenu énoncé > Voix > Français."
                : nil
            return savedVoice
        }

        let frenchVoices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix("fr")
        }
        if frenchVoices.isEmpty { return AVSpeechSynthesisVoice(language: "fr-FR") }

        // Priorité auto : Siri > Premium > Enhanced > compact (robotique, pénalité forte).
        let sorted = frenchVoices.sorted { lhs, rhs in
            func score(_ v: AVSpeechSynthesisVoice) -> Int {
                var s = 0
                if v.language.lowercased() == "fr-fr" { s += 30 }
                if v.name.localizedCaseInsensitiveContains("siri") ||
                   v.identifier.localizedCaseInsensitiveContains("siri") { s += 150 }
                switch v.quality {
                case .premium:  s += 100
                case .enhanced: s += 70
                default: break
                }
                if v.identifier.localizedCaseInsensitiveContains("premium")  { s += 40 }
                if v.identifier.localizedCaseInsensitiveContains("enhanced") { s += 30 }
                if v.identifier.localizedCaseInsensitiveContains("compact")  { s -= 120 }
                return s
            }
            return score(lhs) > score(rhs)
        }

        let best = sorted.first ?? AVSpeechSynthesisVoice(language: "fr-FR")

        func voiceLabel(_ voice: AVSpeechSynthesisVoice?) -> String {
            guard let voice else { return "inconnue" }
            let qualityText: String
            switch voice.quality {
            case .premium: qualityText = "premium"
            case .enhanced: qualityText = "amelioree"
            default: qualityText = "standard"
            }
            return "\(voice.name) (\(qualityText))"
        }

        let chosen: AVSpeechSynthesisVoice? = best

        // Prévenir l'utilisateur si seule une voix compacte est disponible.
        selectedVoiceIsCompact = chosen?.identifier.localizedCaseInsensitiveContains("compact") == true
        if selectedVoiceIsCompact {
            voiceQualityHint = "Pour une voix naturelle : Réglages > Accessibilité > Contenu énoncé > Voix > Français."
        } else {
            voiceQualityHint = nil
        }
        return chosen
    }

    private func startListening() {
        guard canUseVoice else {
            updatePermissionMessage()
            return
        }

        if audioEngine.isRunning {
            stopListening()
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            permissionMessage = "Impossible d'activer le micro."
            return
        }

        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        recognitionRequest?.shouldReportPartialResults = true
        guard let recognitionRequest else {
            permissionMessage = "Impossible de démarrer la dictée."
            return
        }

        let inputNode = audioEngine.inputNode
        inputNode.removeTap(onBus: 0)
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            recognitionRequest.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            permissionMessage = "Le micro n'a pas pu démarrer."
            inputNode.removeTap(onBus: 0)
            return
        }

        transcript = ""
        isListening = true

        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                }
                if error != nil {
                    self.stopListening()
                }
            }
        }
    }

    private func stopListening() {
        isListening = false
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func updatePermissionMessage() {
        if !isSpeechAuthorized && !isMicAuthorized {
            permissionMessage = "Autorise le micro et la reconnaissance vocale dans iOS pour utiliser l'assistant vocal."
            return
        }
        if !isSpeechAuthorized {
            permissionMessage = "La reconnaissance vocale n'est pas autorisée."
            return
        }
        if !isMicAuthorized {
            permissionMessage = "Le micro n'est pas autorisé."
            return
        }
        permissionMessage = nil
    }
}
