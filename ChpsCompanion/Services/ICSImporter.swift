import Foundation

struct ICSEvent: Sendable, Equatable {
    let uid: String
    let summary: String
    let location: String
    let description: String
    let start: Date
    let end: Date
    let isAllDay: Bool
}

/// Analyse iCalendar (RFC 5545) suffisante pour l'export ADE : VEVENT, DTSTART/DTEND (UTC, TZID, VALUE=DATE),
/// lignes repliées et texte échappé.
enum ICSParser {
    static func parse(_ text: String) -> [ICSEvent] {
        var events: [ICSEvent] = []
        var current: [String: (params: [String: String], value: String)]?

        for line in unfold(text) {
            if line == "BEGIN:VEVENT" {
                current = [:]
                continue
            }
            if line == "END:VEVENT" {
                if let fields = current, let event = makeEvent(fields) { events.append(event) }
                current = nil
                continue
            }
            guard current != nil, let colon = firstUnquotedColon(in: line) else { continue }
            let head = line[..<colon]
            let value = String(line[line.index(after: colon)...])
            var segments = head.split(separator: ";").map(String.init)
            let name = segments.removeFirst().uppercased()
            var params: [String: String] = [:]
            for segment in segments {
                let pair = segment.split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2 { params[pair[0].uppercased()] = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            }
            current?[name] = (params, value)
        }
        return events
    }

    private static func makeEvent(_ fields: [String: (params: [String: String], value: String)]) -> ICSEvent? {
        guard let startField = fields["DTSTART"],
              let (start, allDay) = date(startField.value, params: startField.params) else { return nil }
        let end: Date
        if let endField = fields["DTEND"], let (parsed, _) = date(endField.value, params: endField.params) {
            end = parsed
        } else {
            end = allDay ? start.addingTimeInterval(86_400) : start.addingTimeInterval(3600)
        }
        let summary = unescape(fields["SUMMARY"]?.value ?? "Sans titre")
        let uid = fields["UID"]?.value ?? "\(summary)-\(start.timeIntervalSince1970)"
        return ICSEvent(uid: uid,
                        summary: summary,
                        location: unescape(fields["LOCATION"]?.value ?? ""),
                        description: unescape(fields["DESCRIPTION"]?.value ?? ""),
                        start: start, end: end, isAllDay: allDay)
    }

    /// Lignes dépliées : une ligne commençant par un espace ou une tabulation continue la précédente.
    static func unfold(_ text: String) -> [String] {
        var lines: [String] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = raw.first, first == " " || first == "\t", !lines.isEmpty {
                lines[lines.count - 1] += raw.dropFirst()
            } else {
                lines.append(String(raw))
            }
        }
        return lines
    }

    static func unescape(_ value: String) -> String {
        var result = ""
        var iterator = value.makeIterator()
        while let character = iterator.next() {
            guard character == "\\", let next = iterator.next() else {
                result.append(character)
                continue
            }
            switch next {
            case "n", "N": result.append("\n")
            default: result.append(next)
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `20261208T081500Z`, `20261208T091500` (+ TZID) ou `20261208` (journée entière).
    static func date(_ value: String, params: [String: String]) -> (Date, Bool)? {
        let digits = value.filter(\.isNumber)
        func int(_ from: Int, _ length: Int) -> Int? {
            guard digits.count >= from + length else { return nil }
            let start = digits.index(digits.startIndex, offsetBy: from)
            return Int(digits[start..<digits.index(start, offsetBy: length)])
        }
        guard let year = int(0, 4), let month = int(4, 2), let day = int(6, 2) else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        let isAllDay = params["VALUE"] == "DATE" || !value.contains("T")
        if isAllDay {
            calendar.timeZone = .current
            return calendar.date(from: DateComponents(year: year, month: month, day: day)).map { ($0, true) }
        }
        if value.hasSuffix("Z") {
            calendar.timeZone = TimeZone(identifier: "UTC")!
        } else if let tzid = params["TZID"], let zone = TimeZone(identifier: tzid) {
            calendar.timeZone = zone
        } else {
            calendar.timeZone = .current
        }
        let components = DateComponents(year: year, month: month, day: day,
                                        hour: int(8, 2) ?? 0, minute: int(10, 2) ?? 0, second: int(12, 2) ?? 0)
        return calendar.date(from: components).map { ($0, false) }
    }

    private static func firstUnquotedColon(in line: String) -> String.Index? {
        var inQuotes = false
        for index in line.indices {
            switch line[index] {
            case "\"": inQuotes.toggle()
            case ":" where !inQuotes: return index
            default: continue
            }
        }
        return nil
    }
}

/// Téléchargement et analyse de l'emploi du temps hors du thread principal.
actor ICSImporter {
    enum ImportError: LocalizedError {
        case invalidURL
        case http(Int)
        case notCalendar

        var errorDescription: String? {
            switch self {
            case .invalidURL: "Adresse iCal invalide."
            case .http(let code): "Emploi du temps inaccessible (HTTP \(code))."
            case .notCalendar: "Le fichier reçu n'est pas un calendrier iCal."
            }
        }
    }

    func fetch(_ rawURL: String) async throws -> [ICSEvent] {
        var string = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if string.lowercased().hasPrefix("webcal://") { string = "https://" + string.dropFirst("webcal://".count) }
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw ImportError.invalidURL
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ImportError.http(http.statusCode)
        }
        let text = String(decoding: data, as: UTF8.self)
        guard text.contains("BEGIN:VCALENDAR") else { throw ImportError.notCalendar }
        return ICSParser.parse(text)
    }
}

/// Rattache un intitulé d'événement à une UE (mots-clés, puis code, puis intitulé).
enum CourseMatcher {
    struct Candidate: Sendable {
        let code: String
        let title: String
        let keywords: [String]
    }

    static func match(_ text: String, in candidates: [Candidate]) -> String? {
        let haystack = normalize(text)
        guard !haystack.isEmpty else { return nil }
        for candidate in candidates where candidate.keywords.contains(where: { !$0.isEmpty && haystack.contains(normalize($0)) }) {
            return candidate.code
        }
        // Codes comparés sous forme canonique : « CHPS0702 », « CHPS-702 » et « chps 702 » sont la même UE.
        let codesInText = Set(codeKeys(in: text))
        for candidate in candidates {
            if let key = codeKeys(in: candidate.code).first, codesInText.contains(key) { return candidate.code }
            if haystack.contains(normalize(candidate.code)) { return candidate.code }
        }
        for candidate in candidates {
            let title = normalize(candidate.title)
            // Intitulé principal (avant « — » ou « - ») : ADE abrège souvent la suite.
            let head = title.components(separatedBy: CharacterSet(charactersIn: "—-:(")).first?
                .trimmingCharacters(in: .whitespaces) ?? title
            if head.count >= 6 && haystack.contains(head) { return candidate.code }
        }
        return nil
    }

    /// Codes d'UE présents dans un texte, sous forme canonique : lettres en majuscules + numéro
    /// sans zéros de tête, séparateurs ignorés (`CHPS0702` → `CHPS702`, `chps-702` → `CHPS702`).
    static func codeKeys(in text: String) -> [String] {
        text.matches(of: #/([A-Za-z]{2,})[\s\-_.]?(\d{2,})/#).compactMap { match in
            guard let number = Int(match.2) else { return nil }
            return match.1.uppercased() + String(number)
        }
    }

    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
