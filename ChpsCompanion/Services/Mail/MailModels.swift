import Foundation

/// Webmail étudiant de l'URCA (Roundcube 1.6, derrière le CAS).
enum MailEndpoint {
    static let host = "roundcube.univ-reims.fr"
    static let base = URL(string: "https://roundcube.univ-reims.fr/etud/")!
    static let inbox = URL(string: "https://roundcube.univ-reims.fr/etud/?_task=mail&_mbox=INBOX")!
    /// Seuls ces hôtes reçoivent des requêtes (et donc des cookies ou le mot de passe).
    static let allowedHosts: Set<String> = [host, MoodleEndpoint.casHost]

    static func url(_ query: [(String, String)]) -> URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.percentEncodedQuery = query
            .map { "\(MailText.queryEscape($0.0))=\(MailText.queryEscape($0.1))" }
            .joined(separator: "&")
        return components.url!
    }
}

// MARK: - Dossiers

struct MailFolder: Identifiable, Hashable, Sendable {
    enum Role: String, Sendable {
        case inbox, drafts, sent, junk, trash, archive, other

        var symbol: String {
            switch self {
            case .inbox: "tray"
            case .drafts: "doc"
            case .sent: "paperplane"
            case .junk: "xmark.bin"
            case .trash: "trash"
            case .archive: "archivebox"
            case .other: "folder"
            }
        }
    }

    let id: String
    let name: String
    let role: Role
    let depth: Int
    var unread: Int = 0
}

// MARK: - Messages

struct MailAddress: Hashable, Sendable {
    let name: String
    let email: String

    var display: String { name.isEmpty ? email : name }
    /// Forme acceptée par les champs destinataires (« Nom <adresse> »).
    var formatted: String {
        guard !email.isEmpty else { return name }
        return name.isEmpty || name == email ? email : "\(name) <\(email)>"
    }
}

/// Ligne de la liste des messages.
struct MailSummary: Identifiable, Hashable, Sendable {
    let uid: Int
    let mailbox: String
    var people: [MailAddress]
    var subject: String
    var dateText: String
    var sizeText: String
    var isSeen: Bool
    var isAnswered: Bool
    var isForwarded: Bool
    var isFlagged: Bool
    var hasAttachment: Bool
    var isHighPriority: Bool

    var id: String { "\(mailbox)#\(uid)" }
    var peopleText: String {
        let names = people.map(\.display).filter { !$0.isEmpty }
        return names.isEmpty ? "(sans expéditeur)" : names.joined(separator: ", ")
    }
}

struct MailListPage: Sendable {
    var messages: [MailSummary]
    var totalCount: Int
    var pageCount: Int
    var page: Int
    /// Identifiant de recherche Roundcube (pages suivantes d'une recherche).
    var searchID: String?
    var unread: [String: Int]
    var quotaPercent: Int?
    var quotaText: String?
}

struct MailAttachment: Identifiable, Hashable, Sendable {
    let part: String
    let name: String
    let sizeText: String
    let mimeType: String

    var id: String { part }
}

/// Message ouvert.
struct MailMessage: Sendable, Equatable {
    let uid: Int
    let mailbox: String
    let subject: String
    let from: [MailAddress]
    let to: [MailAddress]
    let cc: [MailAddress]
    let replyTo: [MailAddress]
    let dateText: String
    /// Corps HTML nettoyé par Roundcube (sans scripts ; images distantes bloquées tant que `safe` est faux).
    let bodyHTML: String
    let attachments: [MailAttachment]
    let hasBlockedRemoteContent: Bool
    let isSafe: Bool
}

// MARK: - Rédaction

enum MailComposeMode: Sendable, Equatable {
    case new(to: String = "", subject: String = "")
    case reply(uid: Int, mailbox: String)
    case replyAll(uid: Int, mailbox: String)
    case forward(uid: Int, mailbox: String)
    case draft(uid: Int, mailbox: String)
}

struct MailIdentity: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
}

struct ComposeAttachment: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    var sizeText: String = ""
}

/// Session de rédaction ouverte côté Roundcube (`_id`), avec les champs pré-remplis.
struct MailDraft: Sendable {
    let composeID: String
    let identities: [MailIdentity]
    var identityID: String
    var to: String
    var cc: String
    var bcc: String
    var subject: String
    /// Citation (réponse / transfert) renvoyée par Roundcube, en HTML si `quoteIsHTML`.
    var quote: String
    var quoteIsHTML: Bool
    var body: String
    var attachments: [ComposeAttachment]
    var draftSaveID: String
    let maxFileSize: Int
    /// Autres champs du formulaire Roundcube (dossier d'enregistrement, priorité, accusés…), renvoyés tels quels.
    let formFields: [(String, String)]
}

enum MailSendResult: Sendable {
    case sent
    case savedAsDraft
}

/// Requête d'ouverture de la feuille de rédaction.
struct MailComposeRequest: Identifiable {
    let id = UUID()
    let mode: MailComposeMode
}

// MARK: - Erreurs

enum MailError: LocalizedError {
    case expired
    case unexpected(String)
    case server(String)

    var errorDescription: String? {
        switch self {
        case .expired: "La session du webmail expire aussitôt après la connexion. Réessaie dans un instant."
        case .unexpected(let message): message
        case .server(let message): message
        }
    }
}

// MARK: - Texte

enum MailText {
    static func queryEscape(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    /// Décode les entités HTML courantes (`&amp;`, `&#039;`, `&eacute;`…).
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        result.reserveCapacity(text.count)
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            guard character == "&", let semicolon = text[index...].prefix(12).firstIndex(of: ";") else {
                result.append(character)
                index = text.index(after: index)
                continue
            }
            let entity = String(text[text.index(after: index)..<semicolon])
            if let decoded = decode(entity) {
                result.append(decoded)
                index = text.index(after: semicolon)
            } else {
                result.append(character)
                index = text.index(after: index)
            }
        }
        return result
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "eacute": "é", "egrave": "è", "ecirc": "ê", "agrave": "à", "acirc": "â", "ccedil": "ç",
        "ocirc": "ô", "ucirc": "û", "ugrave": "ù", "icirc": "î", "iuml": "ï", "euml": "ë",
        "Eacute": "É", "laquo": "«", "raquo": "»", "hellip": "…", "rsquo": "’", "lsquo": "‘",
        "ndash": "–", "mdash": "—", "euro": "€",
    ]

    private static func decode(_ entity: String) -> String? {
        if entity.hasPrefix("#x") || entity.hasPrefix("#X"), let code = UInt32(entity.dropFirst(2), radix: 16) {
            return Unicode.Scalar(code).map { String(Character($0)) }
        }
        if entity.hasPrefix("#"), let code = UInt32(entity.dropFirst()) {
            return Unicode.Scalar(code).map { String(Character($0)) }
        }
        return named[entity]
    }

    /// Texte visible d'un fragment HTML (balises retirées, entités décodées, espaces resserrés).
    static func plain(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<script[\\s\\S]*?</script>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<style[\\s\\S]*?</style>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        text = decodeEntities(text)
        return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Texte saisi → HTML (paragraphes et retours à la ligne conservés).
    static func html(fromText text: String) -> String {
        text.components(separatedBy: "\n\n")
            .map { "<p>" + escapeHTML($0).replacingOccurrences(of: "\n", with: "<br>") + "</p>" }
            .joined()
    }
}
