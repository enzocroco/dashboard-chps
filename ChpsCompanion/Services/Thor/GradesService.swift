import AppKit
import Foundation
import Observation
import UserNotifications

/// Notes THoR : relevé à la demande, en n'utilisant eduVPN que le temps strictement nécessaire.
///
/// 1. Si THoR répond déjà (VPN ouvert par l'utilisateur, ou réseau du campus), on lit sans toucher au VPN.
/// 2. Sinon, on ouvre eduVPN (l'utilisateur clique « Connecter » : eduVPN refuse d'être démarré par une autre app),
///    on attend que THoR réponde, on lit les notes, puis on coupe aussitôt le tunnel qu'on a fait ouvrir.
/// Les notes sont gardées sur le Mac : elles restent consultables VPN coupé.
@MainActor
@Observable
final class GradesService {
    enum Phase: Equatable {
        case idle
        case checking
        /// En attente du clic « Connecter » dans eduVPN.
        case waitingForVPN
        case fetching
        case failed(String)
    }

    private(set) var snapshot: ThorSnapshot?
    private(set) var phase: Phase = .idle
    /// Dernière information sur le VPN (« eduVPN déconnecté automatiquement »…).
    private(set) var vpnNote: String?
    /// Nouvelles notes du dernier relevé.
    private(set) var lastNewGrades: [ThorNewGrade] = []

    var isBusy: Bool {
        switch phase {
        case .checking, .waitingForVPN, .fetching: true
        default: false
        }
    }

    var isEduVPNInstalled: Bool { EduVPN.appURL != nil }

    /// Relevé automatique (sans VPN) au plus toutes les 6 h, si THoR est joignable de lui-même.
    private static let opportunisticInterval: TimeInterval = 6 * 3600
    /// Délai laissé pour cliquer « Connecter » (connexion CAS de eduVPN comprise).
    private static let vpnTimeout: Duration = .seconds(240)

    private let client = ThorClient()
    private var waitTask: Task<Void, Never>?
    private let cacheURL: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Thor", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        cacheURL = base.appendingPathComponent("notes.json")
        if let data = try? Data(contentsOf: cacheURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            snapshot = try? decoder.decode(ThorSnapshot.self, from: data)
        }
    }

    // MARK: Relevé

    /// Relevé demandé par l'utilisateur : passe par eduVPN si nécessaire.
    func refresh() {
        guard !isBusy else { return }
        waitTask?.cancel()
        waitTask = Task { await run(allowVPN: true) }
    }

    /// Abandonne l'attente du VPN (rien n'a été ouvert de notre fait).
    func cancel() {
        waitTask?.cancel()
        waitTask = nil
        phase = .idle
        vpnNote = nil
    }

    /// Toutes les 15 min : si THoR est joignable sans rien faire (VPN déjà ouvert, campus) et que les notes datent, on relève.
    func runPeriodically() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(900))
            guard !isBusy, credentials() != nil else { continue }
            let age = snapshot.map { Date.now.timeIntervalSince($0.fetchedAt) } ?? .infinity
            guard age > Self.opportunisticInterval else { continue }
            await run(allowVPN: false)
        }
    }

    private func run(allowVPN: Bool) async {
        guard let credentials = credentials() else {
            phase = .failed("Aucun identifiant URCA enregistré : connecte-toi dans la section Moodle (même compte).")
            return
        }
        vpnNote = nil
        phase = .checking
        if await client.isReachable() {
            await fetch(credentials)
            return
        }
        guard allowVPN else {
            phase = .idle
            return
        }
        guard isEduVPNInstalled else {
            phase = .failed("THoR n'est accessible que via le VPN de l'URCA, et eduVPN n'est pas installé.")
            return
        }

        let wasConnected = EduVPN.status() == .connected
        EduVPN.openApp()
        phase = .waitingForVPN
        let deadline = ContinuousClock.now + Self.vpnTimeout
        var reachable = false
        while !Task.isCancelled, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1500))
            // On n'interroge THoR qu'une fois le tunnel annoncé ouvert par macOS.
            let status = EduVPN.status()
            guard status == .connected || status == .unknown else { continue }
            if await client.isReachable() {
                reachable = true
                break
            }
        }
        guard !Task.isCancelled else { return }
        guard reachable else {
            phase = .failed("THoR ne répond toujours pas. Vérifie la connexion dans eduVPN, puis réessaie.")
            return
        }

        NSApp.activate()
        await fetch(credentials)
        if !wasConnected {
            // Le VPN n'était ouvert que pour ce relevé : on le referme tout de suite.
            if EduVPN.disconnect() {
                try? await Task.sleep(for: .seconds(2))
                vpnNote = EduVPN.status() == .connected
                    ? "Pense à déconnecter eduVPN : macOS n'a pas confirmé la coupure."
                    : "eduVPN déconnecté automatiquement après le relevé."
            } else {
                vpnNote = "Pense à déconnecter eduVPN : macOS a refusé la coupure automatique."
            }
        }
    }

    private func fetch(_ credentials: MoodleCredentials) async {
        phase = .fetching
        do {
            let fresh = try await client.fetchGrades(credentials: credentials)
            let added = fresh.newGrades(since: snapshot)
            snapshot = fresh
            lastNewGrades = added
            save(fresh)
            phase = .idle
            if !added.isEmpty { await notify(added) }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: Données

    /// Unité THoR correspondant à une UE de l'app.
    func unit(for course: Course) -> ThorUnit? {
        snapshot?.allUnits.first { $0.matches(course) }
    }

    private func credentials() -> MoodleCredentials? {
        Keychain.load(account: "moodle.cas").flatMap { try? JSONDecoder().decode(MoodleCredentials.self, from: $0) }
    }

    private func save(_ snapshot: ThorSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        // Notes personnelles : fichier protégé, dans le conteneur de l'app.
        try? data.write(to: cacheURL, options: .atomic)
    }

    private func notify(_ grades: [ThorNewGrade]) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let content = UNMutableNotificationContent()
        if grades.count == 1, let grade = grades.first {
            content.title = "Nouvelle note · \(grade.unitTitle)"
            content.body = "\(grade.exam) : \(GradeText.format(grade.grade)) / 20"
        } else {
            content.title = "\(grades.count) nouvelles notes sur THoR"
            content.body = Set(grades.map(\.unitTitle)).sorted().joined(separator: ", ")
        }
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: "thor-\(Date.now.timeIntervalSince1970)", content: content, trigger: nil))
    }
}
