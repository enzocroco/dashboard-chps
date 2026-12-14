import Foundation

/// Connexion au CAS de l'URCA (cas.univ-reims.fr), partagée par Moodle et le webmail.
enum CASLogin {
    /// Si `response` est la page de connexion du CAS, envoie le formulaire avec les identifiants
    /// et renvoie la réponse du service après redirection. Sinon (session CAS déjà ouverte), la renvoie telle quelle.
    ///
    /// Lève `MoodleError.rejected` quand le CAS refuse : l'appelant doit alors cesser de réessayer
    /// avec ces identifiants (risque de blocage du compte).
    static func complete(_ response: MoodleResponse,
                         http: MoodleHTTP,
                         credentials: MoodleCredentials) async throws -> MoodleResponse {
        guard response.url.host == MoodleEndpoint.casHost else { return response }
        let page = try MoodlePage(url: response.url, data: response.body)
        guard let form = page.first("//form[@id='fm1']") else {
            throw MoodleError.unexpected("Formulaire CAS introuvable : la page de connexion a changé.")
        }
        var fields: [(String, String)] = []
        for input in page.elements(".//input[@type='hidden'][@name]", in: form) {
            guard let name = input.attribute(forName: "name")?.stringValue else { continue }
            fields.append((name, input.attribute(forName: "value")?.stringValue ?? ""))
        }
        guard fields.contains(where: { $0.0 == "execution" }) else {
            throw MoodleError.unexpected("Formulaire CAS introuvable : la page de connexion a changé.")
        }
        fields.append(("username", credentials.username))
        fields.append(("password", credentials.password))
        let action = HTML.attribute("action", of: form) ?? "login"
        guard let target = URL(string: action, relativeTo: response.url)?.absoluteURL else {
            throw MoodleError.unexpected("Adresse du formulaire CAS invalide.")
        }
        let result = try await http.request(target, method: "POST", body: MoodleForm.encode(fields),
                                            contentType: "application/x-www-form-urlencoded")

        guard result.url.host == MoodleEndpoint.casHost else { return result }
        if result.status == 401 {
            throw MoodleError.rejected("Le CAS a refusé l'identifiant ou le mot de passe. Vérifie-les dans Réglages → Moodle.")
        }
        let refused = try? MoodlePage(url: result.url, data: result.body)
        let title = refused.map { $0.text($0.first("//h1 | //h2 | //title")) } ?? ""
        throw MoodleError.rejected("Le CAS demande une étape supplémentaire (double authentification, mot de passe expiré…)\(title.isEmpty ? "" : " : « \(title) »"). Connecte-toi une fois dans ton navigateur.")
    }
}
