import Foundation
import LocalAuthentication
import SwiftUI

/// Gère le verrouillage de l'application par biométrie (Face ID / Touch ID).
/// Verrouille automatiquement après 2 minutes d'inactivité en arrière-plan.
@MainActor
final class AppLockManager: ObservableObject {

    static let enabledKey = "appLockEnabled"
    private static let timeoutKey = "appLockTimeoutSeconds"

    /// Délais disponibles pour le verrouillage automatique.
    static let availableTimeouts: [(label: String, seconds: Int)] = [
        ("30 secondes", 30),
        ("1 minute", 60),
        ("2 minutes", 120),
        ("5 minutes", 300),
        ("10 minutes", 600),
    ]

    /// Délai configurable (lu depuis UserDefaults, 120 s par défaut).
    private var lockDelay: TimeInterval {
        let stored = UserDefaults.standard.integer(forKey: Self.timeoutKey)
        return stored > 0 ? TimeInterval(stored) : 120
    }

    /// Lecture/écriture du délai en secondes.
    var lockTimeoutSeconds: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: Self.timeoutKey)
            return stored > 0 ? stored : 120
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.timeoutKey)
            objectWillChange.send()
        }
    }

    @Published var isLocked: Bool
    private var backgroundedAt: Date?
    /// Indique si le verrouillage au lancement a déjà été déclenché.
    /// Stocké ici (pas dans la vue) pour éviter la race condition Face ID.
    private(set) var hasLockedOnLaunch = false

    init() {
        let enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        if enabled {
            isLocked = true
            hasLockedOnLaunch = true   // déjà verrouillé → pas de second appel possible
        } else {
            isLocked = false
        }
    }

    // MARK: - Paramètre activé/désactivé

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if !newValue { isLocked = false }
        }
    }

    // MARK: - Gestion des transitions de scène

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            // Seul le vrai passage en arrière-plan démarre le timer
            if backgroundedAt == nil { backgroundedAt = Date() }
        case .inactive:
            // .inactive seul (notification, Centre de contrôle, Face ID system UI…)
            // ne doit PAS démarrer le timer — l'utilisateur n'a pas quitté l'app
            break
        case .active:
            defer { backgroundedAt = nil }
            guard isEnabled else { return }
            let elapsed = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
            if elapsed >= lockDelay { isLocked = true }
        @unknown default:
            break
        }
    }

    /// Verrouille au premier lancement si l'option est activée.
    /// Idempotent : sans effet si déjà appelé (init l'a déjà fait).
    func lockOnLaunchIfNeeded() {
        guard !hasLockedOnLaunch else { return }
        hasLockedOnLaunch = true
        if isEnabled { isLocked = true }
    }

    // MARK: - Authentification biométrique

    func authenticate() async {
        let context = LAContext()
        var error: NSError?

        let canUseBiometrics = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        let canUsePasscode   = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)

        guard canUseBiometrics || canUsePasscode else {
            // Aucune protection disponible → déverrouillage automatique
            isLocked = false
            return
        }

        let policy: LAPolicy = canUseBiometrics
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication

        do {
            let success = try await context.evaluatePolicy(
                policy,
                localizedReason: "Déverrouillez Ma banque pour accéder à vos données financières."
            )
            if success { isLocked = false }
        } catch {
            // L'utilisateur a annulé ou l'authentification a échoué → reste verrouillé.
        }
    }

    // MARK: - Icône biométrique

    var biometricSystemImage: String {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else {
            return "lock.open.fill"
        }
        return ctx.biometryType == .faceID ? "faceid" : "touchid"
    }
}
