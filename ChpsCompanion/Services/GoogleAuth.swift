import AppKit
import AuthenticationServices
import CryptoKit
import Foundation

// MARK: - Configuration OAuth

/// OAuth 2.0 « application installée » avec PKCE, sans secret client.
/// L'identifiant client doit être de type **iOS** dans Google Cloud Console : Google lui associe
/// le schéma de redirection inversé `com.googleusercontent.apps.<id>`.
enum GoogleOAuthConfig {
    static let authorizationEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    static let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!
    static let revokeEndpoint = URL(string: "https://oauth2.googleapis.com/revoke")!

    static let scopes = [
        "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
        "https://www.googleapis.com/auth/calendar.events",
        "https://www.googleapis.com/auth/calendar.app.created",
    ]

    private static let clientSuffix = ".apps.googleusercontent.com"

    static func isValid(clientID: String) -> Bool {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix(clientSuffix) && trimmed.count > clientSuffix.count
    }

    static func redirectScheme(for clientID: String) -> String? {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValid(clientID: trimmed) else { return nil }
        return "com.googleusercontent.apps." + trimmed.dropLast(clientSuffix.count)
    }
}

enum GoogleAuthError: LocalizedError {
    case invalidClientID
    case cancelled
    case missingCode(String?)
    case tokenRequest(String)
    case notSignedIn

    var errorDescription: String? {
        switch self {
        case .invalidClientID:
            "Identifiant client invalide : il doit se terminer par .apps.googleusercontent.com."
        case .cancelled:
            "Connexion annulée."
        case .missingCode(let reason):
            "Google n'a pas renvoyé d'autorisation\(reason.map { " (\($0))" } ?? "")."
        case .tokenRequest(let message):
            "Échange de jeton refusé : \(message)"
        case .notSignedIn:
            "Compte Google non connecté."
        }
    }
}

struct GoogleTokens: Codable, Sendable {
    var clientID: String
    var accessToken: String
    var refreshToken: String?
    var expiry: Date
}

struct AuthorizationGrant: Sendable {
    let code: String
    let verifier: String
    let redirectURI: String
    let clientID: String
}

// MARK: - Session interactive (navigateur système)

@MainActor
final class GoogleSignInFlow: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func authorize(clientID rawClientID: String) async throws -> AuthorizationGrant {
        let clientID = rawClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = GoogleOAuthConfig.redirectScheme(for: clientID) else {
            throw GoogleAuthError.invalidClientID
        }
        let redirectURI = "\(scheme):/oauth2redirect"
        let verifier = PKCE.makeVerifier()
        let state = PKCE.makeVerifier(length: 24)

        var components = URLComponents(url: GoogleOAuthConfig.authorizationEndpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: GoogleOAuthConfig.scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: PKCE.challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "prompt", value: "consent"),
        ]

        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: components.url!, callbackURLScheme: scheme) { url, error in
                if let url {
                    continuation.resume(returning: url)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: GoogleAuthError.cancelled)
                } else {
                    continuation.resume(throwing: error ?? GoogleAuthError.missingCode(nil))
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() {
                continuation.resume(throwing: GoogleAuthError.missingCode("la fenêtre de connexion n'a pas pu s'ouvrir"))
            }
        }
        session = nil

        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state else {
            throw GoogleAuthError.missingCode("état de session inattendu")
        }
        guard let code = items.first(where: { $0.name == "code" })?.value else {
            throw GoogleAuthError.missingCode(items.first(where: { $0.name == "error" })?.value)
        }
        return AuthorizationGrant(code: code, verifier: verifier, redirectURI: redirectURI, clientID: clientID)
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
        }
    }
}

enum PKCE {
    static func makeVerifier(length: Int = 64) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in alphabet[Int(generator.next(upperBound: UInt(alphabet.count)))] })
    }

    static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Jetons (trousseau + rafraîchissement)

actor GoogleTokenStore {
    private static let account = "google-oauth-tokens"

    private var tokens: GoogleTokens?
    private var refreshTask: Task<GoogleTokens, any Error>?

    init() {
        tokens = Keychain.load(account: Self.account).flatMap { try? JSONDecoder().decode(GoogleTokens.self, from: $0) }
    }

    var isSignedIn: Bool { tokens?.refreshToken != nil || (tokens.map { $0.expiry > .now } ?? false) }

    func exchange(_ grant: AuthorizationGrant) async throws {
        let response = try await Self.tokenRequest([
            "client_id": grant.clientID,
            "code": grant.code,
            "code_verifier": grant.verifier,
            "grant_type": "authorization_code",
            "redirect_uri": grant.redirectURI,
        ])
        let newTokens = GoogleTokens(clientID: grant.clientID,
                                     accessToken: response.accessToken,
                                     refreshToken: response.refreshToken,
                                     expiry: Date.now.addingTimeInterval(TimeInterval(response.expiresIn)))
        try store(newTokens)
    }

    /// Jeton d'accès valide, rafraîchi si besoin (un seul rafraîchissement à la fois).
    func validAccessToken() async throws -> String {
        guard let current = tokens else { throw GoogleAuthError.notSignedIn }
        if current.expiry.timeIntervalSinceNow > 60 { return current.accessToken }
        if let refreshTask { return try await refreshTask.value.accessToken }
        guard let refreshToken = current.refreshToken else { throw GoogleAuthError.notSignedIn }

        let task = Task { () throws -> GoogleTokens in
            let response = try await Self.tokenRequest([
                "client_id": current.clientID,
                "refresh_token": refreshToken,
                "grant_type": "refresh_token",
            ])
            return GoogleTokens(clientID: current.clientID,
                                accessToken: response.accessToken,
                                refreshToken: response.refreshToken ?? refreshToken,
                                expiry: Date.now.addingTimeInterval(TimeInterval(response.expiresIn)))
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let refreshed = try await task.value
            try store(refreshed)
            return refreshed.accessToken
        } catch GoogleAuthError.tokenRequest(let message) where message.contains("invalid_grant") {
            // Accès révoqué côté Google : on oublie les jetons.
            clear()
            throw GoogleAuthError.notSignedIn
        }
    }

    func signOut() async {
        if let token = tokens?.refreshToken ?? tokens?.accessToken {
            var request = URLRequest(url: GoogleOAuthConfig.revokeEndpoint)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = FormEncoding.encode(["token": token])
            _ = try? await URLSession.shared.data(for: request)
        }
        clear()
    }

    private func store(_ newTokens: GoogleTokens) throws {
        tokens = newTokens
        try Keychain.save(JSONEncoder().encode(newTokens), account: Self.account)
    }

    private func clear() {
        tokens = nil
        Keychain.delete(account: Self.account)
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let expiresIn: Int
        let refreshToken: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
        }
    }

    private static func tokenRequest(_ parameters: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: GoogleOAuthConfig.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = FormEncoding.encode(parameters)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw GoogleAuthError.tokenRequest(String(decoding: data, as: UTF8.self))
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }
}

enum FormEncoding {
    static func encode(_ parameters: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = parameters
            .sorted { $0.key < $1.key }
            .map { key, value in
                "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
            }
            .joined(separator: "&")
        return Data(body.utf8)
    }
}
