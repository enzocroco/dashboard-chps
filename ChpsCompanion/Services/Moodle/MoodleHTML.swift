import Foundation

/// Page HTML Moodle analysée (XPath via `XMLDocument`, HTML nettoyé par tidy).
/// Non `Sendable` : ne quitte jamais l'acteur qui l'a créée.
final class MoodlePage {
    let url: URL
    let html: String
    let document: XMLDocument

    init(url: URL, data: Data) throws {
        self.url = url
        self.html = String(decoding: data, as: UTF8.self)
        do {
            // Analyse depuis une `String` : l'UTF-8 est préservé même sans `<meta charset>`.
            document = try XMLDocument(xmlString: html, options: [.documentTidyHTML])
        } catch {
            throw MoodleError.unexpected("Page Moodle illisible (\(url.path)).")
        }
    }

    func nodes(_ xpath: String, in node: XMLNode? = nil) -> [XMLNode] {
        (try? (node ?? document).nodes(forXPath: xpath)) ?? []
    }

    func first(_ xpath: String, in node: XMLNode? = nil) -> XMLNode? {
        nodes(xpath, in: node).first
    }

    func elements(_ xpath: String, in node: XMLNode? = nil) -> [XMLElement] {
        nodes(xpath, in: node).compactMap { $0 as? XMLElement }
    }

    var title: String {
        MoodleText.collapse(first("//title")?.stringValue ?? "")
    }

    /// Contenu principal de la page.
    var main: XMLNode? { first("//*[@role='main']") }

    /// Texte visible d'un nœud, sans scripts, menus ni textes réservés aux lecteurs d'écran.
    func text(_ node: XMLNode?) -> String {
        guard let node, let copy = node.copy() as? XMLNode else { return "" }
        let noise = [
            ".//script", ".//style", ".//noscript", ".//button", ".//template",
            ".//*[\(HTML.cls("sr-only"))]", ".//*[\(HTML.cls("accesshide"))]",
            ".//*[\(HTML.cls("visually-hidden"))]", ".//*[\(HTML.cls("dropdown-menu"))]",
        ].joined(separator: " | ")
        for junk in (try? copy.nodes(forXPath: noise)) ?? [] { junk.detach() }
        return MoodleText.collapse(copy.stringValue ?? "")
    }

    /// Lignes « intitulé → valeur » d'un tableau (statut d'un devoir).
    func keyValueRows(_ table: XMLNode?) -> [(label: String, value: String)] {
        guard let table else { return [] }
        return nodes(".//tr", in: table).compactMap { row in
            let cells = nodes("./th | ./td", in: row)
            guard cells.count >= 2 else { return nil }
            let label = text(cells[0])
            let value = text(cells[1])
            return label.isEmpty ? nil : (label, value)
        }
    }
}

enum HTML {
    /// Prédicat XPath « l'élément a la classe `name` ».
    static func cls(_ name: String) -> String {
        "contains(concat(' ', normalize-space(@class), ' '), ' \(name) ')"
    }

    static func attribute(_ name: String, of node: XMLNode?) -> String? {
        (node as? XMLElement)?.attribute(forName: name)?.stringValue
    }

    static func sesskey(in html: String) -> String? {
        html.firstMatch(of: #/"sesskey":"([^"]+)"/#).map { String($0.output.1) }
    }

    /// La réponse montre que la session Moodle n'est pas (ou plus) ouverte.
    static func isLoggedOut(url: URL, html: String) -> Bool {
        url.host == MoodleEndpoint.casHost
            || url.path.hasPrefix("/login/index.php")
            || html.contains(#/<body[^>]*\bnotloggedin\b/#)
    }

    /// Extrait l'objet JSON passé à une fonction JavaScript (`form_filemanager.init(Y, {...})`).
    static func jsonObject(after marker: String, in html: String) -> [String: Any]? {
        guard let markerRange = html.range(of: marker),
              let start = html[markerRange.lowerBound...].firstIndex(of: "{") else { return nil }
        var depth = 0
        var quoted = false
        var index = start
        while index < html.endIndex {
            let character = html[index]
            if quoted {
                if character == "\\" {
                    index = html.index(after: index)
                    if index == html.endIndex { break }
                } else if character == "\"" {
                    quoted = false
                }
            } else if character == "\"" {
                quoted = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    let slice = html[start...index]
                    return (try? JSONSerialization.jsonObject(with: Data(slice.utf8))) as? [String: Any]
                }
            }
            index = html.index(after: index)
        }
        return nil
    }
}

// MARK: - Lecture tolérante du JSON de Moodle (identifiants tantôt nombres, tantôt chaînes)

enum JSONValue {
    static func string(_ value: Any?) -> String? {
        switch value {
        case let string as String: string
        case let number as NSNumber: number.stringValue
        default: nil
        }
    }

    static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: number.intValue
        case let string as String: Int(string)
        default: nil
        }
    }

    static func double(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber: number.doubleValue
        case let string as String: Double(string)
        default: nil
        }
    }

    static func bool(_ value: Any?) -> Bool? {
        switch value {
        case let number as NSNumber: number.boolValue
        case let string as String: ["1", "true"].contains(string.lowercased())
        default: nil
        }
    }

    static func dictionaries(_ value: Any?) -> [[String: Any]] {
        value as? [[String: Any]] ?? []
    }

    static func url(_ value: Any?) -> URL? {
        guard let string = string(value), !string.isEmpty else { return nil }
        return URL(string: string, relativeTo: MoodleEndpoint.origin)?.absoluteURL
    }
}
