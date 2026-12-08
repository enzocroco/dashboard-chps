import Foundation

// MARK: - Modèles de l'API Calendar v3

struct GCalendar: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let summary: String
    let primary: Bool?
    let accessRole: String?
    let backgroundColor: String?

    var isWritable: Bool { accessRole == "owner" || accessRole == "writer" }
}

struct GEvent: Decodable, Sendable {
    struct Time: Decodable, Sendable {
        let dateTime: String?
        let date: String?
        let timeZone: String?
    }

    struct ExtendedProperties: Decodable, Sendable {
        let `private`: [String: String]?
    }

    let id: String
    let status: String?
    let summary: String?
    let description: String?
    let location: String?
    let start: Time?
    let end: Time?
    let extendedProperties: ExtendedProperties?

    /// Événement créé par cette app (échéance de devoir) : à ne pas réimporter.
    var isCreatedByApp: Bool { extendedProperties?.private?[GEventPayload.marker] != nil }
}

/// Corps envoyé pour créer / mettre à jour une échéance.
struct GEventPayload: Encodable, Sendable {
    static let marker = "chpsCompanion"

    struct Time: Encodable, Sendable {
        let dateTime: String
        let timeZone: String
    }

    struct Reminders: Encodable, Sendable {
        struct Override: Encodable, Sendable {
            let method: String
            let minutes: Int
        }

        let useDefault: Bool
        let overrides: [Override]
    }

    struct ExtendedProperties: Encodable, Sendable {
        let `private`: [String: String]
    }

    let summary: String
    let description: String
    let location: String?
    let start: Time
    let end: Time
    let colorId: String?
    let reminders: Reminders
    let extendedProperties: ExtendedProperties
}

enum GoogleAPIError: LocalizedError {
    case http(Int, String)

    var isNotFound: Bool {
        if case .http(let code, _) = self { return code == 404 || code == 410 }
        return false
    }

    var errorDescription: String? {
        switch self {
        case .http(let code, let body):
            let message = (try? JSONDecoder().decode(GoogleErrorBody.self, from: Data(body.utf8)))?.error.message
            return "Google Calendar (\(code)) : \(message ?? "réponse inattendue")"
        }
    }

    private struct GoogleErrorBody: Decodable {
        struct Inner: Decodable { let message: String }
        let error: Inner
    }
}

// MARK: - Client REST

actor GoogleCalendarClient {
    private let tokens: GoogleTokenStore
    private let base = URL(string: "https://www.googleapis.com/calendar/v3")!

    init(tokens: GoogleTokenStore) {
        self.tokens = tokens
    }

    func calendars() async throws -> [GCalendar] {
        struct Page: Decodable { let items: [GCalendar]?; let nextPageToken: String? }
        var result: [GCalendar] = []
        var pageToken: String?
        repeat {
            var query = [URLQueryItem(name: "maxResults", value: "250")]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: Page = try await send("GET", path: "users/me/calendarList", query: query)
            result += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken != nil
        return result
    }

    func events(calendarID: String, from: Date, to: Date) async throws -> [GEvent] {
        struct Page: Decodable { let items: [GEvent]?; let nextPageToken: String? }
        var result: [GEvent] = []
        var pageToken: String?
        repeat {
            var query = [
                URLQueryItem(name: "timeMin", value: RFC3339.string(from)),
                URLQueryItem(name: "timeMax", value: RFC3339.string(to)),
                URLQueryItem(name: "singleEvents", value: "true"),
                URLQueryItem(name: "orderBy", value: "startTime"),
                URLQueryItem(name: "maxResults", value: "2500"),
            ]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: Page = try await send("GET", path: "calendars/\(Self.escape(calendarID))/events", query: query)
            result += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken != nil
        return result
    }

    func insert(_ payload: GEventPayload, calendarID: String) async throws -> GEvent {
        try await send("POST", path: "calendars/\(Self.escape(calendarID))/events", body: payload)
    }

    func patch(eventID: String, _ payload: GEventPayload, calendarID: String) async throws -> GEvent {
        try await send("PATCH", path: "calendars/\(Self.escape(calendarID))/events/\(Self.escape(eventID))", body: payload)
    }

    func delete(eventID: String, calendarID: String) async throws {
        do {
            let _: Empty = try await send("DELETE", path: "calendars/\(Self.escape(calendarID))/events/\(Self.escape(eventID))")
        } catch let error as GoogleAPIError where error.isNotFound {
            // Déjà supprimé côté Google.
        }
    }

    func createCalendar(named name: String) async throws -> GCalendar {
        struct Body: Encodable { let summary: String; let timeZone: String }
        struct Created: Decodable { let id: String; let summary: String }
        let created: Created = try await send("POST", path: "calendars",
                                              body: Body(summary: name, timeZone: TimeZone.current.identifier))
        return GCalendar(id: created.id, summary: created.summary, primary: false, accessRole: "owner", backgroundColor: nil)
    }

    // MARK: Transport

    private struct Empty: Decodable {}

    private func send<Response: Decodable>(_ method: String, path: String, query: [URLQueryItem] = [],
                                           body: (any Encodable & Sendable)? = nil) async throws -> Response {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        // Les segments variables sont déjà échappés par `escape(_:)`.
        components.percentEncodedPath = base.path + "/" + path
        if !query.isEmpty { components.queryItems = query }

        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(try await tokens.validAccessToken())", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GoogleAPIError.http(0, "") }
        guard (200..<300).contains(http.statusCode) else {
            throw GoogleAPIError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        if data.isEmpty, let empty = Empty() as? Response { return empty }
        return try JSONDecoder().decode(Response.self, from: data)
    }

    private static func escape(_ component: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return component.addingPercentEncoding(withAllowedCharacters: allowed) ?? component
    }
}

// MARK: - Dates RFC 3339

enum RFC3339 {
    static func string(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func date(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: string)
    }

    /// Date « journée entière » (`yyyy-MM-dd`), au début du jour local.
    static func day(_ string: String) -> Date? {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
