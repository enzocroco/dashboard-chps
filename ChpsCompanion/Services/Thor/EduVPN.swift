import AppKit
import SystemConfiguration

/// Pilotage minimal de la connexion eduVPN (service VPN `org.eduvpn.app` de macOS).
///
/// eduVPN interdit d'ouvrir le tunnel hors de son app (`preventConnectionInitiatedOutsideApp`) :
/// on ouvre donc l'app pour que l'utilisateur clique sur « Connecter », puis on coupe le tunnel
/// nous-mêmes dès que la lecture est faite (l'arrêt, lui, est autorisé).
@MainActor
enum EduVPN {
    static let bundleID = "org.eduvpn.app"

    enum Status: Equatable {
        case notInstalled
        case disconnected
        case connecting
        case connected
        case disconnecting
        case unknown
    }

    static var appURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    /// Identifiant du service réseau eduVPN (Réglages Système → VPN).
    static func serviceID() -> String? {
        guard let prefs = SCPreferencesCreate(nil, "DashboardCHPS" as CFString, nil),
              let services = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] else { return nil }
        for service in services {
            let name = SCNetworkServiceGetName(service) as String? ?? ""
            guard let interface = SCNetworkServiceGetInterface(service) else { continue }
            let type = SCNetworkInterfaceGetInterfaceType(interface) as String? ?? ""
            let isVPN = type.localizedCaseInsensitiveContains("vpn") || type.contains(bundleID)
            if isVPN, name.localizedCaseInsensitiveContains("eduvpn") || type.contains(bundleID) {
                return SCNetworkServiceGetServiceID(service) as String?
            }
        }
        return nil
    }

    static func status() -> Status {
        guard appURL != nil else { return .notInstalled }
        guard let id = serviceID(),
              let connection = SCNetworkConnectionCreateWithServiceID(nil, id as CFString, nil, nil) else { return .unknown }
        switch SCNetworkConnectionGetStatus(connection) {
        case .connected: return .connected
        case .connecting: return .connecting
        case .disconnecting: return .disconnecting
        case .disconnected: return .disconnected
        default: return .unknown
        }
    }

    /// Ouvre eduVPN au premier plan (l'utilisateur y clique sur « Connecter »).
    static func openApp() {
        guard let url = appURL else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    /// Coupe le tunnel. Renvoie `false` si macOS refuse (l'utilisateur devra le faire dans eduVPN).
    @discardableResult
    static func disconnect() -> Bool {
        guard let id = serviceID(),
              let connection = SCNetworkConnectionCreateWithServiceID(nil, id as CFString, nil, nil) else { return false }
        return SCNetworkConnectionStop(connection, true)
    }
}
