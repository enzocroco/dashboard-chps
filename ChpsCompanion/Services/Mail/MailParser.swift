import Foundation

/// Lecture des réponses de Roundcube 1.6 (webmail étudiant URCA).
///
/// Les actions « distantes » (`_remote=1`) renvoient un JSON dont le champ `exec` contient des appels
/// JavaScript, un par ligne (`this.add_message_row(12,{…},{…},false);`) : leurs arguments sont du JSON valide.
/// Les pages (aperçu, rédaction) sont du HTML produit par le thème Elastic.
enum MailParser {
    struct Call {
        let name: String
        let args: [Any]
    }

    // MARK: Appels `exec`

    static func calls(in exec: String) -> [Call] {
        exec.split(separator: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("this."), let open = line.firstIndex(of: "("),
                  let close = line.range(of: ");", options: .backwards), open < close.lowerBound else { return nil }
            let name = String(line[line.index(line.startIndex, offsetBy: 5)..<open])
            let inner = line[line.index(after: open)..<close.lowerBound]
            guard let data = "[\(inner)]".data(using: .utf8),
                  let args = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [Any] else {
                return Call(name: name, args: [])
            }
            return Call(name: name, args: args)
        }
    }

    // MARK: Liste

    static func listPage(_ json: [String: Any], mailbox: String, searchID: String?) -> MailListPage {
        let env = json["env"] as? [String: Any] ?? [:]
        var messages: [MailSummary] = []
        var unread: [String: Int] = [:]
        var quota: [String: Any]?
        for call in calls(in: json["exec"] as? String ?? "") {
            switch call.name {
            case "add_message_row":
                if let summary = summary(call.args, mailbox: env["mailbox"] as? String ?? mailbox) { messages.append(summary) }
            case "set_unread_count":
                if let folder = call.args.first as? String, let count = JSONValue.int(call.args[safe: 1]) { unread[folder] = count }
            case "set_quota":
                quota = call.args.first as? [String: Any]
            default:
                break
            }
        }
        return MailListPage(messages: messages,
                            totalCount: JSONValue.int(env["messagecount"]) ?? messages.count,
                            pageCount: max(JSONValue.int(env["pagecount"]) ?? 1, 1),
                            page: JSONValue.int(env["current_page"]) ?? 1,
                            searchID: env["search_request"] as? String ?? searchID,
                            unread: unread,
                            quotaPercent: JSONValue.int(quota?["percent"]),
                            quotaText: (quota?["title"] as? String).map(MailText.plain))
    }

    static func summary(_ args: [Any], mailbox: String) -> MailSummary? {
        guard let uid = JSONValue.int(args.first), let cols = args[safe: 1] as? [String: Any] else { return nil }
        let flags = args[safe: 2] as? [String: Any] ?? [:]
        let ctype = (flags["ctype"] as? String ?? "").lowercased()
        let isSet: (String) -> Bool = { (JSONValue.int(flags[$0]) ?? 0) != 0 || (flags[$0] as? Bool ?? false) }
        return MailSummary(
            uid: uid,
            mailbox: flags["mbox"] as? String ?? mailbox,
            people: addresses(inHTML: cols["fromto"] as? String ?? cols["from"] as? String ?? cols["to"] as? String ?? ""),
            subject: MailText.plain(cols["subject"] as? String ?? ""),
            dateText: MailText.plain(cols["date"] as? String ?? ""),
            sizeText: MailText.plain(cols["size"] as? String ?? ""),
            isSeen: isSet("seen"),
            isAnswered: isSet("answered"),
            isForwarded: isSet("forwarded"),
            isFlagged: isSet("flagged"),
            hasAttachment: ctype.hasPrefix("multipart/m") || ctype.hasPrefix("application/"),
            isHighPriority: (JSONValue.int(flags["prio"]) ?? 3) < 3
        )
    }

    static func unreadCounts(exec: String) -> [String: Int] {
        var result: [String: Int] = [:]
        for call in calls(in: exec) where call.name == "set_unread_count" {
            if let folder = call.args.first as? String, let count = JSONValue.int(call.args[safe: 1]) { result[folder] = count }
        }
        return result
    }

    // MARK: Adresses

    private static let contactRegex = try! NSRegularExpression(
        pattern: #"<(span|a)\b([^>]*class="[^"]*rcmContactAddress[^"]*"[^>]*)>([\s\S]*?)</\1>"#)

    /// Adresses balisées par Roundcube (`<span title="adresse" class="rcmContactAddress">Nom</span>`).
    static func addresses(inHTML html: String) -> [MailAddress] {
        let ns = html as NSString
        let found = contactRegex.matches(in: html, range: NSRange(location: 0, length: ns.length)).map { match in
            let attributes = ns.substring(with: match.range(at: 2))
            let label = MailText.plain(ns.substring(with: match.range(at: 3)))
            var email = attribute("title", in: attributes).map(MailText.decodeEntities) ?? ""
            if !email.contains("@"), let href = attribute("href", in: attributes).map(MailText.decodeEntities),
               href.lowercased().hasPrefix("mailto:") {
                email = String(href.dropFirst(7)).components(separatedBy: "?").first ?? ""
                email = email.removingPercentEncoding ?? email
            }
            if !email.contains("@"), label.contains("@") { email = label }
            return MailAddress(name: label == email ? "" : label, email: email)
        }
        if !found.isEmpty { return found }
        let text = MailText.plain(html)
        return text.isEmpty ? [] : [MailAddress(name: text.contains("@") ? "" : text, email: text.contains("@") ? text : "")]
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        guard let range = tag.range(of: "\\b\(name)=\"([^\"]*)\"", options: .regularExpression) else { return nil }
        let match = String(tag[range])
        return String(match.dropFirst(name.count + 2).dropLast())
    }

    // MARK: Message (aperçu)

    static func message(html: String, uid: Int, mailbox: String, safe: Bool) -> MailMessage {
        var subject = firstMatch(#"<h2[^>]*class="subject"[^>]*>([\s\S]*?)</h2>"#, in: html) ?? ""
        subject = subject.replacingOccurrences(of: #"<span class="voice">[\s\S]*?</span>"#, with: "", options: .regularExpression)
        subject = subject.replacingOccurrences(of: #"<a\b[\s\S]*?</a>"#, with: "", options: .regularExpression)

        func header(_ name: String) -> String {
            firstMatch(#"<td[^>]*class="header \#(name)\b[^"]*"[^>]*>([\s\S]*?)</td>"#, in: html) ?? ""
        }

        return MailMessage(
            uid: uid,
            mailbox: mailbox,
            subject: MailText.plain(subject),
            from: addresses(inHTML: header("from")),
            to: addresses(inHTML: header("to")),
            cc: addresses(inHTML: header("cc")),
            replyTo: addresses(inHTML: header("replyto")),
            dateText: MailText.plain(header("date")),
            bodyHTML: element(id: "messagebody", in: html) ?? "",
            attachments: attachments(in: html),
            hasBlockedRemoteContent: !safe && html.contains("remote-objects-message"),
            isSafe: safe
        )
    }

    static func attachments(in html: String) -> [MailAttachment] {
        guard let list = firstMatch(#"(<ul[^>]*id="attachment-list"[\s\S]*?</ul>)"#, in: html) else { return [] }
        let items = matches(#"<li\b([^>]*)>([\s\S]*?)</li>"#, in: list)
        var seen = Set<String>()
        return items.compactMap { groups in
            let item = groups[1]
            guard let href = firstMatch(#"href="([^"]*_part=[^"]*)""#, in: item).map(MailText.decodeEntities),
                  let part = URLComponents(string: href.replacingOccurrences(of: "./?", with: "https://x/?"))?
                    .queryItems?.first(where: { $0.name == "_part" })?.value,
                  seen.insert(part).inserted else { return nil }
            let name = firstMatch(#"class="attachment-name"[^>]*>([\s\S]*?)</span>"#, in: item).map(MailText.plain)
                ?? attribute("title", in: item).map(MailText.decodeEntities)
                ?? "Pièce jointe \(part)"
            let size = firstMatch(#"class="attachment-size"[^>]*>([\s\S]*?)</span>"#, in: item).map(MailText.plain) ?? ""
            let classes = attribute("class", in: groups[0]) ?? ""
            return MailAttachment(part: part, name: name,
                                  sizeText: size.trimmingCharacters(in: CharacterSet(charactersIn: "()~ ")),
                                  mimeType: classes.replacingOccurrences(of: " ", with: "/"))
        }
    }

    /// Contenu d'un `<div id="…">`, en suivant l'imbrication des `<div>`.
    static func element(id: String, in html: String) -> String? {
        let ns = html as NSString
        var start = ns.range(of: "<div id=\"\(id)\"")
        if start.location == NSNotFound { start = ns.range(of: "id=\"\(id)\"") }
        guard start.location != NSNotFound else { return nil }
        let openEnd = ns.range(of: ">", range: NSRange(location: start.location, length: ns.length - start.location))
        guard openEnd.location != NSNotFound else { return nil }
        let contentStart = openEnd.location + 1
        let pattern = try! NSRegularExpression(pattern: "<div\\b|</div\\s*>", options: [.caseInsensitive])
        var location = contentStart
        var depth = 1
        while let match = pattern.firstMatch(in: html, range: NSRange(location: location, length: ns.length - location)) {
            depth += ns.substring(with: match.range).hasPrefix("</") ? -1 : 1
            if depth == 0 { return ns.substring(with: NSRange(location: contentStart, length: match.range.location - contentStart)) }
            location = match.range.location + match.range.length
        }
        return ns.substring(from: contentStart)
    }

    // MARK: Pages et environnement

    /// Objet passé à `rcmail.set_env({…})` (le premier, le plus complet).
    static func env(in html: String) -> [String: Any]? {
        guard let marker = html.range(of: "rcmail.set_env(") else { return nil }
        guard let object = balancedJSON(in: html, from: marker.upperBound),
              let data = object.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static func balancedJSON(in text: String, from start: String.Index) -> String? {
        guard let open = text[start...].firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var index = open
        while index < text.endIndex {
            let character = text[index]
            if inString {
                if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if character == "{" || character == "[" {
                depth += 1
            } else if character == "}" || character == "]" {
                depth -= 1
                if depth == 0 { return String(text[open...index]) }
            }
            index = text.index(after: index)
        }
        return nil
    }

    static func folders(env: [String: Any]) -> [MailFolder] {
        let boxes = env["mailboxes"] as? [String: Any] ?? [:]
        let delimiter = env["delimiter"] as? String ?? "."
        var order = (env["mailboxes_list"] as? [Any])?.compactMap { $0 as? String } ?? []
        if order.isEmpty {
            order = boxes.keys.sorted { lhs, rhs in
                if lhs == "INBOX" { return true }
                if rhs == "INBOX" { return false }
                return lhs.localizedStandardCompare(rhs) == .orderedAscending
            }
        }
        return order.compactMap { id in
            guard let box = boxes[id] as? [String: Any], !(box["virtual"] as? Bool ?? false) else { return nil }
            let role = MailFolder.Role(rawValue: (box["class"] as? String ?? "").lowercased()) ?? .other
            let components = id.components(separatedBy: delimiter).count
            let depth = role == .other ? max(0, components - (id.hasPrefix("INBOX\(delimiter)") ? 2 : 1)) : 0
            return MailFolder(id: id, name: MailText.decodeEntities(box["name"] as? String ?? id), role: role, depth: depth)
        }
    }

    // MARK: Rédaction

    static func draft(html: String, mode: MailComposeMode) -> MailDraft? {
        let env = env(in: html) ?? [:]
        guard let composeID = inputValue("_id", in: html) ?? env["compose_id"] as? String, !composeID.isEmpty else { return nil }

        var identities: [MailIdentity] = []
        var selected: String?
        if let select = firstMatch(#"<select[^>]*name="_from"[^>]*>([\s\S]*?)</select>"#, in: html) {
            for groups in matches(#"<option\b([^>]*)>([\s\S]*?)</option>"#, in: select) {
                guard let value = attribute("value", in: groups[0]) else { continue }
                identities.append(MailIdentity(id: value, label: MailText.plain(groups[1])))
                if groups[0].contains("selected") { selected = value }
            }
        }

        let prefill = textarea("_message", in: html) ?? ""
        let isHTML = inputValue("_is_html", in: html) == "1"
        var body = ""
        var quote = prefill
        if case .draft = mode {
            body = isHTML ? MailText.text(fromHTML: prefill) : prefill
            quote = ""
        }

        var attachments: [ComposeAttachment] = []
        if let list = firstMatch(#"(<ul[^>]*id="attachment-list"[\s\S]*?</ul>)"#, in: html) {
            for groups in matches(#"<li\b([^>]*)>([\s\S]*?)</li>"#, in: list) {
                guard let id = attribute("id", in: groups[0]), id.hasPrefix("rcmfile") else { continue }
                let name = firstMatch(#"class="attachment-name"[^>]*>([\s\S]*?)</span>"#, in: groups[1]).map(MailText.plain)
                    ?? MailText.plain(groups[1])
                attachments.append(ComposeAttachment(id: String(id.dropFirst("rcmfile".count)), name: name))
            }
        }

        return MailDraft(
            composeID: composeID,
            identities: identities,
            identityID: selected ?? identities.first?.id ?? "",
            to: textarea("_to", in: html) ?? "",
            cc: textarea("_cc", in: html) ?? "",
            bcc: textarea("_bcc", in: html) ?? "",
            subject: inputValue("_subject", in: html) ?? "",
            quote: quote.trimmingCharacters(in: .whitespacesAndNewlines),
            quoteIsHTML: isHTML,
            body: body,
            attachments: attachments,
            draftSaveID: inputValue("_draft_saveid", in: html) ?? "",
            maxFileSize: JSONValue.int(env["max_filesize"]) ?? 20 * 1024 * 1024,
            formFields: formFields(in: html)
        )
    }

    /// Champs du formulaire de rédaction (valeurs par défaut choisies par Roundcube).
    static func formFields(in html: String) -> [(String, String)] {
        // Les options (dossier « Envoyés », priorité, accusés) sont hors de la balise <form> : on lit toute la page.
        let form = html
        let ignored: Set<String> = ["_q", "_attachments[]", "_search", "_scope"]
        var fields: [(String, String)] = []
        for groups in matches(#"(<input\b[^>]*>)"#, in: form) {
            let tag = groups[0]
            guard let name = attribute("name", in: tag), name.hasPrefix("_"), !ignored.contains(name),
                  !fields.contains(where: { $0.0 == name }) else { continue }
            let type = (attribute("type", in: tag) ?? "text").lowercased()
            if type == "file" || type == "button" || type == "submit" { continue }
            if (type == "checkbox" || type == "radio") && !tag.contains("checked") { continue }
            fields.append((name, attribute("value", in: tag).map(MailText.decodeEntities) ?? (type == "checkbox" ? "1" : "")))
        }
        for groups in matches(#"<select\b([^>]*)>([\s\S]*?)</select>"#, in: form) {
            guard let name = attribute("name", in: groups[0]), name.hasPrefix("_") else { continue }
            let options = matches(#"<option\b([^>]*)>"#, in: groups[1]).map { $0[0] }
            let chosen = options.first { $0.contains("selected") } ?? options.first
            if let chosen { fields.append((name, attribute("value", in: chosen).map(MailText.decodeEntities) ?? "")) }
        }
        return fields
    }

    static func textarea(_ name: String, in html: String) -> String? {
        firstMatch(#"<textarea[^>]*\bname="\#(name)"[^>]*>([\s\S]*?)</textarea>"#, in: html).map(MailText.decodeEntities)
    }

    static func inputValue(_ name: String, in html: String) -> String? {
        guard let tag = firstMatch(#"(<input\b[^>]*\bname="\#(name)"[^>]*>)"#, in: html) else { return nil }
        return attribute("value", in: tag).map(MailText.decodeEntities)
    }

    /// Issue d'un envoi (page renvoyée dans le cadre caché de Roundcube).
    static func sendOutcome(html: String, draft: Bool) -> Result<String?, MailError> {
        if html.contains("sent_successfully") { return .success(nil) }
        if draft, let range = html.range(of: "set_draft_id(") {
            let id = html[range.upperBound...].prefix(80).split(separator: ")").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) }
            return .success(id)
        }
        if let message = firstMatch(#"display_message\("((?:\\.|[^"\\])*)",\s*"error""#, in: html) {
            let decoded = (try? JSONSerialization.jsonObject(with: Data("\"\(message)\"".utf8), options: .fragmentsAllowed) as? String) ?? message
            return .failure(.server(MailText.plain(decoded)))
        }
        return .failure(.unexpected("Le webmail n'a pas confirmé l'envoi. Vérifie le dossier « Envoyés » avant de réessayer."))
    }

    // MARK: Utilitaires

    static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (1..<match.numberOfRanges).map { index in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension MailText {
    /// HTML → texte, en gardant les retours à la ligne (brouillons repris en texte).
    static func text(fromHTML html: String) -> String {
        var text = html.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "</(p|div|li|h[1-6]|tr)>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = decodeEntities(text)
        return text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
