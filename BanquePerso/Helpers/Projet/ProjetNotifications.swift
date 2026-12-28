import Foundation
import UserNotifications

/// Rappels locaux de la checklist « À faire » : une notification à 9 h le premier jour
/// de chaque période qui contient encore des tâches non cochées.
enum ProjetNotifications {
    private static let prefixe = "projet-checklist-"
    private static let cleActive = "projetChecklistNotifications"

    static func estActive(profileId: UUID) -> Bool {
        UserDefaults.standard.bool(forKey: ProfileStore.defaultsKey(cleActive, profileId: profileId))
    }

    /// Jour du rappel d'une période écrite en toutes lettres (« Mars 2027 », « Avril – juin 2027 », « Été 2027 », « 2028 »).
    /// `nil` sans année (ex. « Si un enfant arrive »).
    static func dateDebut(periode: String) -> DateComponents? {
        let mots = ProjetTexte.mots(periode)
        guard let annee = mots.compactMap(Int.init).first(where: { (2000...2100).contains($0) }) else { return nil }
        let mois = ["janvier", "fevrier", "mars", "avril", "mai", "juin", "juillet", "aout", "septembre", "octobre", "novembre", "decembre"]
        let (m, d): (Int, Int)
        if let trouve = mots.lazy.compactMap({ mois.firstIndex(of: $0) }).first {
            (m, d) = (trouve + 1, 1)
        } else if mots.contains("ete") {
            (m, d) = (7, 1)
        } else if mots.contains("fin") {
            (m, d) = (11, 15)
        } else {
            (m, d) = (3, 1)
        }
        return DateComponents(year: annee, month: m, day: d, hour: 9, minute: 0)
    }

    /// Active / désactive les rappels (demande l'autorisation si besoin).
    static func definir(active: Bool, taches: [ProjetTache], profileId: UUID) {
        UserDefaults.standard.set(active, forKey: ProfileStore.defaultsKey(cleActive, profileId: profileId))
        if active {
            NotificationScheduler.requestAuthorization { _ in
                reprogrammer(taches: taches, profileId: profileId)
            }
        } else {
            reprogrammer(taches: taches, profileId: profileId)
        }
    }

    /// Supprime puis replanifie les rappels du profil selon l'état des tâches.
    static func reprogrammer(taches: [ProjetTache], profileId: UUID) {
        let prefixeProfil = prefixe + profileId.uuidString + "-"
        // Copie valeur : les @Model ne doivent pas quitter le MainActor.
        var restantes: [String: Int] = [:]
        var ordre: [String] = []
        for t in taches {
            if restantes[t.periode] == nil { ordre.append(t.periode); restantes[t.periode] = 0 }
            if !t.faite { restantes[t.periode, default: 0] += 1 }
        }
        let active = estActive(profileId: profileId)
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { demandes in
            let anciens = demandes.map(\.identifier).filter { $0.hasPrefix(prefixeProfil) }
            center.removePendingNotificationRequests(withIdentifiers: anciens)
            guard active else { return }
            let maintenant = Date()
            for periode in ordre {
                guard let n = restantes[periode], n > 0,
                      let comps = dateDebut(periode: periode),
                      let date = Calendar.current.date(from: comps), date > maintenant
                else { continue }
                let content = UNMutableNotificationContent()
                content.title = "Projet immo — \(periode)"
                content.body = n == 1 ? "1 chose à faire cette période." : "\(n) choses à faire cette période."
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let id = prefixeProfil + ProjetTexte.normaliser(periode)
                center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
                    if let error {
                        AppLogger.data.error("Projet : notification \(id) non planifiée — \(error.localizedDescription)")
                    }
                }
            }
        }
    }
}
