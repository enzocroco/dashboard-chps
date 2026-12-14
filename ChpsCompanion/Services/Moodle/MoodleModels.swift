import Foundation

// Données Moodle (URCA) renvoyées par `MoodleClient`, toutes `Sendable`.
// Portage natif du serveur MCP https://github.com/Lappom/urca-moodle-mcp.

enum MoodleEndpoint {
    static let moodleHost = "cours.univ-reims.fr"
    static let casHost = "cas.univ-reims.fr"
    static let origin = URL(string: "https://cours.univ-reims.fr")!
    static let loginURL = URL(string: "https://cours.univ-reims.fr/login/index.php?authCAS=CAS")!
    /// Seuls ces hôtes reçoivent des requêtes (et donc des cookies ou le mot de passe).
    static let allowedHosts: Set<String> = [moodleHost, casHost]
}

enum MoodleLinks {
    /// Lien de devoir Moodle URCA (`https://cours.univ-reims.fr/mod/assign/view.php?id=…`).
    static func isAssignment(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.host == MoodleEndpoint.moodleHost,
              url.path == "/mod/assign/view.php" else { return false }
        let id = URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems?.first { $0.name == "id" }?.value
        return id.flatMap(Int.init).map { $0 > 0 } ?? false
    }

    static func isAssignment(_ link: String?) -> Bool {
        isAssignment(link.flatMap(URL.init(string:)))
    }
}

struct MoodleCredentials: Codable, Sendable, Equatable {
    var username: String
    var password: String
}

enum MoodleError: LocalizedError, Equatable {
    case noCredentials
    /// Refus définitif du CAS : ne jamais réessayer avec les mêmes identifiants (risque de blocage du compte).
    case rejected(String)
    case external(String)
    case expired
    case http(Int, String?)
    case unexpected(String)
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .noCredentials: "Aucun identifiant URCA enregistré. Connecte-toi dans Réglages → Moodle."
        case .rejected(let message): message
        case .external(let url): "Lien externe non suivi : \(url)"
        case .expired: "La session Moodle expire aussitôt après la connexion."
        case .http(let status, let message):
            "Moodle a répondu HTTP \(status)\(message.map { " : \($0)" } ?? "")."
        case .unexpected(let message): message
        case .refused(let message): message
        }
    }

    var isAuthFailure: Bool {
        switch self {
        case .noCredentials, .rejected: true
        default: false
        }
    }
}

struct MoodleCourse: Sendable, Identifiable, Hashable {
    let id: Int
    let fullName: String
    let shortName: String
    let category: String
    /// Progression d'achèvement (0…1), si le cours la suit.
    let progress: Double?
    let viewURL: URL

    /// Texte de recherche normalisé (sans accents, minuscules).
    var searchKey: String { MoodleText.fold("\(fullName) \(shortName) \(category)") }
}

struct MoodleDeadline: Sendable, Identifiable, Hashable {
    let id: Int
    let name: String
    let dueDate: Date
    let module: String
    let courseID: Int?
    let courseName: String
    let url: URL?
    let actionName: String?

    var isOverdue: Bool { dueDate < .now }
    var isAssignment: Bool { module == "assign" }

    /// Clé stable de rapprochement avec un devoir de l'app (lien de l'activité, sinon id d'événement).
    var key: String { url.map { "moodle:\($0.absoluteString)" } ?? "moodle:event:\(id)" }

    /// Échéance à 00:00 (Paris) : le rendu se fait en réalité la veille au soir.
    var isMidnight: Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris") ?? .current
        let parts = calendar.dateComponents([.hour, .minute], from: dueDate)
        return parts.hour == 0 && parts.minute == 0
    }
}

/// Devoir non rendu auquel Moodle n'associe aucune date (absent de tout calendrier).
struct MoodleUndatedAssignment: Sendable, Identifiable, Hashable {
    var id: String { url.absoluteString }
    let name: String
    let courseID: Int
    let courseName: String
    let url: URL
    /// La page n'a pas pu être lue : à vérifier dans le navigateur.
    let needsCheck: Bool
}

struct MoodleModule: Sendable, Identifiable, Hashable {
    let id: String
    let name: String
    /// Type Moodle : resource, folder, assign, forum, url, page, quiz…
    let module: String
    let url: URL?
    let isVisible: Bool
    let isCompleted: Bool

    var isDownloadable: Bool { module == "resource" && url != nil && isVisible }
    var isAssignment: Bool { module == "assign" && url != nil }

    var symbol: String { Self.symbol(for: module) }

    static func symbol(for module: String) -> String {
        switch module {
        case "resource": "doc"
        case "folder": "folder"
        case "assign": "tray.and.arrow.up"
        case "forum": "bubble.left.and.bubble.right"
        case "url": "link"
        case "page", "book": "doc.richtext"
        case "quiz": "checklist"
        case "label": "text.alignleft"
        default: "square.dashed"
        }
    }

    var typeName: String {
        switch module {
        case "resource": "Fichier"
        case "folder": "Dossier"
        case "assign": "Devoir"
        case "forum": "Forum"
        case "url": "Lien"
        case "page": "Page"
        case "book": "Livre"
        case "quiz": "Test"
        default: module.capitalized
        }
    }
}

struct MoodleSection: Sendable, Identifiable, Hashable {
    let id: String
    let title: String
    let isVisible: Bool
    let isSubsection: Bool
    let url: URL?
    let modules: [MoodleModule]
}

struct MoodleNotification: Sendable, Identifiable, Hashable {
    let id: Int
    let subject: String
    let body: String
    let date: Date
    let isRead: Bool
    let url: URL?
}

struct MoodleGradeLine: Sendable, Identifiable, Hashable {
    var id: String { "\(index)-\(name)" }
    let index: Int
    let name: String
    let grade: String
    let range: String?
    let feedback: String?

    /// Note ramenée sur 20 si Moodle la donne sous la forme « 14,50 » avec un barème « 0–20 ».
    var valueOn20: Double? {
        guard let value = MoodleText.number(in: grade) else { return nil }
        if let range, let max = MoodleText.rangeMax(range), max > 0 { return value / max * 20 }
        return value <= 20 ? value : nil
    }
}

// MARK: - Dépôt de devoir

enum MoodleSubmissionMode: String, CaseIterable, Identifiable, Sendable {
    case add, replace
    var id: String { rawValue }
    var title: String { self == .add ? "Ajouter" : "Remplacer tout" }
}

struct MoodleLocalFile: Sendable, Hashable {
    let url: URL
    let name: String
    let size: Int
    let sha256: String
}

struct MoodleRemoteFile: Sendable, Hashable {
    let filename: String
    let filepath: String
    let size: Int
}

/// Récapitulatif présenté avant tout envoi. Rien n'est déposé tant que l'utilisateur n'a pas confirmé.
struct MoodleSubmissionPlan: Sendable, Identifiable {
    let id = UUID()
    let assignmentID: Int
    let title: String
    let pageURL: URL
    let dates: [String]
    let status: [(label: String, value: String)]
    let mode: MoodleSubmissionMode
    let files: [MoodleLocalFile]
    let existing: [MoodleRemoteFile]
    let existingFingerprint: String
    let statement: String
    let notice: String
    let createdAt = Date.now

    /// Le récapitulatif n'est valable que 15 minutes, comme dans le serveur MCP.
    var isExpired: Bool { Date.now.timeIntervalSince(createdAt) > 15 * 60 }
}

struct MoodleSubmissionResult: Sendable {
    /// Fichiers enregistrés seulement en brouillon : validation finale à faire dans le navigateur.
    let isDraft: Bool
    let pageURL: URL
    let status: [(label: String, value: String)]
}

// MARK: - Texte

enum MoodleText {
    /// Minuscules sans accents, pour les recherches.
    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
    }

    /// Supprime les balises et décode les entités HTML (`&amp;`, `&#039;`, `&eacute;`…).
    static func plain(_ html: String) -> String {
        let collapsed: String
        if html.contains("<") || html.contains("&") {
            let wrapped = "<html><body><div>\(html)</div></body></html>"
            if let document = try? XMLDocument(xmlString: wrapped, options: [.documentTidyHTML]),
               let body = try? document.nodes(forXPath: "//body").first {
                collapsed = body.stringValue ?? html
            } else {
                collapsed = html
            }
        } else {
            collapsed = html
        }
        return collapse(collapsed)
    }

    static func collapse(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Premier nombre d'une cellule de note (« 14,50 », « 12.5 / 20 »).
    static func number(in text: String) -> Double? {
        guard let match = text.firstMatch(of: #/-?\d+(?:[.,]\d+)?/#) else { return nil }
        return Double(match.output.replacingOccurrences(of: ",", with: "."))
    }

    /// Borne haute d'un barème « 0–20 », « 0,00–100,00 ».
    static func rangeMax(_ text: String) -> Double? {
        let numbers = text.matches(of: #/\d+(?:[.,]\d+)?/#).compactMap {
            Double($0.output.replacingOccurrences(of: ",", with: "."))
        }
        return numbers.count >= 2 ? numbers.last : nil
    }
}
