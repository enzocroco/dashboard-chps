import Foundation

/// Lecture des notes THoR au nom de l'utilisateur (connexion CAS, lecture seule).
actor ThorClient {
    private var http = MoodleHTTP(allowedHosts: ThorEndpoint.allowedHosts)

    /// THoR répond-il ? Sans VPN ni réseau URCA, le nom ne se résout même pas : l'échec est immédiat.
    func isReachable() async -> Bool {
        // Session neuve à chaque essai : pas de connexion ni de résolution DNS gardées d'avant le VPN.
        let probe = MoodleHTTP(allowedHosts: [ThorEndpoint.host])
        guard let response = try? await probe.request(ThorEndpoint.base, timeout: 5) else { return false }
        return response.url.host == ThorEndpoint.host && response.status < 500
    }

    func fetchGrades(credentials: MoodleCredentials) async throws -> ThorSnapshot {
        http = MoodleHTTP(allowedHosts: ThorEndpoint.allowedHosts)
        var response = try await http.request(ThorEndpoint.login)
        response = try await CASLogin.complete(response, http: http, credentials: credentials)
        guard response.url.host == ThorEndpoint.host else {
            throw MoodleError.unexpected("THoR n'a pas ouvert de session après la connexion CAS.")
        }
        let page = try await http.request(ThorEndpoint.grades)
        guard page.url.host == ThorEndpoint.host, page.url.path.hasSuffix("notes.php"), page.status == 200 else {
            throw MoodleError.unexpected("La page « Mes notes » de THoR est inaccessible (HTTP \(page.status)).")
        }
        let semesters = ThorParser.semesters(html: page.text)
        guard !semesters.isEmpty else {
            throw MoodleError.unexpected("Aucune note lisible sur THoR : la page a peut-être changé.")
        }
        await http.clearCookies()
        return ThorSnapshot(fetchedAt: .now, semesters: semesters)
    }
}
