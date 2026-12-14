import Foundation

/// Réponse HTTP finale (après redirections).
struct MoodleResponse: Sendable {
    let url: URL
    let status: Int
    let mimeType: String
    let headers: [String: String]
    let body: Data

    var isOK: Bool { (200..<300).contains(status) }
    var isHTML: Bool { mimeType.contains("html") }
    var text: String { String(decoding: body, as: UTF8.self) }
}

/// Fichier téléchargé dans un dossier temporaire.
struct MoodleDownload: Sendable {
    let url: URL
    let fileURL: URL
    let status: Int
    let mimeType: String
    let byteSize: Int
}

/// Client HTTP avec cookies en mémoire cloisonnés par hôte, et redirections suivies à la main :
/// chaque saut est vérifié contre `MoodleEndpoint.allowedHosts` avant d'envoyer le moindre cookie.
/// Portage de `src/http.ts` du serveur MCP.
actor MoodleHTTP {
    private static let userAgent = "Mozilla/5.0 (Macintosh; compatible; ChpsCompanion; urca-moodle-mcp)"
    private static let maxRedirects = 15

    private let session: URLSession
    private var cookies: [String: [String: String]] = [:]
    /// Seuls ces hôtes reçoivent des requêtes (Moodle par défaut, Roundcube pour les mails).
    private let allowedHosts: Set<String>

    init(allowedHosts: Set<String> = MoodleEndpoint.allowedHosts) {
        self.allowedHosts = allowedHosts
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept-Language": "fr-FR,fr;q=0.9"]
        configuration.timeoutIntervalForRequest = 30
        session = URLSession(configuration: configuration, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    func clearCookies() {
        cookies.removeAll()
    }

    // MARK: Requêtes

    func request(_ target: URL,
                 method: String = "GET",
                 body: Data? = nil,
                 contentType: String? = nil,
                 headers: [String: String] = [:],
                 timeout: TimeInterval = 30) async throws -> MoodleResponse {
        var url = target
        var method = method
        var body = body
        var contentType = contentType
        for _ in 0...Self.maxRedirects {
            var request = try makeRequest(url, method: method, body: body, contentType: contentType, timeout: timeout)
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw MoodleError.unexpected("Réponse réseau illisible.")
            }
            store(http, for: url)
            if let next = redirectTarget(http, from: url) {
                url = next
                // Comme un navigateur : après une redirection, un POST devient un GET sans corps.
                if http.statusCode != 307 && http.statusCode != 308 {
                    method = "GET"
                    body = nil
                    contentType = nil
                }
                continue
            }
            return MoodleResponse(url: url, status: http.statusCode, mimeType: http.mimeType ?? "",
                                  headers: Self.headers(of: http), body: data)
        }
        throw MoodleError.unexpected("Trop de redirections.")
    }

    /// Téléchargement direct sur disque (fichiers de cours, jusqu'à 500 Mo).
    func download(_ target: URL, timeout: TimeInterval = 300) async throws -> MoodleDownload {
        var url = target
        for _ in 0...Self.maxRedirects {
            let request = try makeRequest(url, method: "GET", body: nil, contentType: nil, timeout: timeout)
            let (temporary, response) = try await session.download(for: request)
            guard let http = response as? HTTPURLResponse else {
                try? FileManager.default.removeItem(at: temporary)
                throw MoodleError.unexpected("Réponse réseau illisible.")
            }
            store(http, for: url)
            if let next = redirectTarget(http, from: url) {
                try? FileManager.default.removeItem(at: temporary)
                url = next
                continue
            }
            // Le fichier temporaire de URLSession peut disparaître : on le déplace tout de suite.
            let kept = FileManager.default.temporaryDirectory
                .appendingPathComponent("moodle-\(UUID().uuidString)", isDirectory: false)
            try FileManager.default.moveItem(at: temporary, to: kept)
            let size = (try? kept.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return MoodleDownload(url: url, fileURL: kept, status: http.statusCode,
                                  mimeType: http.mimeType ?? "", byteSize: size)
        }
        throw MoodleError.unexpected("Trop de redirections.")
    }

    /// Envoi d'un corps déjà écrit sur disque (multipart des dépôts), sans redirection attendue.
    func upload(_ target: URL, fromFile file: URL, contentType: String, headers: [String: String] = [:],
                timeout: TimeInterval) async throws -> MoodleResponse {
        var request = try makeRequest(target, method: "POST", body: nil, contentType: contentType, timeout: timeout)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.upload(for: request, fromFile: file)
        guard let http = response as? HTTPURLResponse else {
            throw MoodleError.unexpected("Réponse réseau illisible.")
        }
        store(http, for: target)
        return MoodleResponse(url: target, status: http.statusCode, mimeType: http.mimeType ?? "",
                              headers: Self.headers(of: http), body: data)
    }

    // MARK: Détails

    private func makeRequest(_ url: URL, method: String, body: Data?, contentType: String?,
                             timeout: TimeInterval) throws -> URLRequest {
        guard url.scheme == "https", let host = url.host, allowedHosts.contains(host) else {
            throw MoodleError.external(url.absoluteString)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        request.httpShouldHandleCookies = false
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let jar = cookies[host], !jar.isEmpty {
            request.setValue(jar.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        return request
    }

    private func redirectTarget(_ response: HTTPURLResponse, from url: URL) -> URL? {
        guard (300..<400).contains(response.statusCode),
              let location = response.value(forHTTPHeaderField: "Location"),
              let next = URL(string: location, relativeTo: url)?.absoluteURL else { return nil }
        return next
    }

    private func store(_ response: HTTPURLResponse, for url: URL) {
        guard let host = url.host else { return }
        let fields = Self.headers(of: response)
        let parsed = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        guard !parsed.isEmpty else { return }
        var jar = cookies[host] ?? [:]
        for cookie in parsed {
            let expired = cookie.expiresDate.map { $0 <= .now } ?? false
            if expired || cookie.value.isEmpty || cookie.value == "deleted" {
                jar.removeValue(forKey: cookie.name)
            } else {
                jar[cookie.name] = cookie.value
            }
        }
        cookies[host] = jar
    }

    private static func headers(of response: HTTPURLResponse) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let key = key as? String, let value = value as? String { result[key] = value }
        }
        return result
    }
}

/// Refuse toutes les redirections automatiques : `MoodleHTTP` les suit lui-même, hôte par hôte.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

// MARK: - Encodage de formulaires

enum MoodleForm {
    private static let allowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._*")
        return set
    }()

    /// `application/x-www-form-urlencoded`, champs répétables, ordre conservé.
    static func encode(_ fields: [(String, String)]) -> Data {
        let pairs = fields.map { "\(escape($0.0))=\(escape($0.1))" }
        return Data(pairs.joined(separator: "&").utf8)
    }

    private static func escape(_ value: String) -> String {
        // `alphanumerics` inclut des lettres non ASCII : on n'accepte que l'ASCII tel quel.
        var output = ""
        for scalar in value.unicodeScalars {
            if scalar == " " {
                output += "+"
            } else if scalar.isASCII, allowed.contains(scalar) {
                output.unicodeScalars.append(scalar)
            } else {
                for byte in String(scalar).utf8 { output += String(format: "%%%02X", byte) }
            }
        }
        return output
    }
}
