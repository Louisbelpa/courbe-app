import Foundation
import Network
import SwiftUI

/// Surveille la connectivité réseau et expose un état observable pour les vues.
/// Usage : .environmentObject(NetworkMonitor.shared) puis @EnvironmentObject var network: NetworkMonitor
@MainActor
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()

    @Published private(set) var isConnected: Bool = true
    @Published private(set) var connectionType: ConnectionType = .unknown

    enum ConnectionType: String {
        case wifi = "Wi-Fi"
        case cellular = "Cellulaire"
        case wired = "Filaire"
        case unknown = "Inconnu"
    }

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.perso.BanquePerso.networkMonitor")

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasConnected = self.isConnected
                self.isConnected = path.status == .satisfied

                if path.usesInterfaceType(.wifi) {
                    self.connectionType = .wifi
                } else if path.usesInterfaceType(.cellular) {
                    self.connectionType = .cellular
                } else if path.usesInterfaceType(.wiredEthernet) {
                    self.connectionType = .wired
                } else {
                    self.connectionType = .unknown
                }

                if wasConnected && !self.isConnected {
                    AppLogger.network.warning("Connexion réseau perdue")
                } else if !wasConnected && self.isConnected {
                    AppLogger.network.info("Connexion réseau rétablie (\(self.connectionType.rawValue))")
                }
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}

// MARK: - Bannière hors-ligne réutilisable

/// Bannière discrète affichée en haut de l'écran quand le réseau est indisponible.
struct OfflineBanner: View {
    @EnvironmentObject private var network: NetworkMonitor

    var body: some View {
        if !network.isConnected {
            HStack(spacing: 8) {
                Image(systemName: "wifi.slash")
                    .font(.caption)
                Text("Hors ligne — les syncs sont suspendues")
                    .font(.caption)
                    .fontWeight(.medium)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(AppDesign.orange)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
