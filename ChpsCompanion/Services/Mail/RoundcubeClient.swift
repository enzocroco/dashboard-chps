import Foundation

/// Accès au webmail étudiant URCA (Roundcube) au nom de l'utilisateur, via le CAS.
///
/// Roundcube n'a pas d'API publique : le client rejoue les requêtes de l'interface web
/// (actions `_remote=1` authentifiées par le jeton `X-Roundcube-Request`) et lit le HTML des aperçus.
/// Le mot de passe n'est envoyé qu'au CAS ; les cookies ne quittent jamais roundcube/cas.univ-reims.fr.
actor RoundcubeClient {
    struct Bootstrap: Sendable {
        let folders: [MailFolder]
        let quotaPercent: Int?
        let quotaText: String?
    }

    private let http = MoodleHTTP(allowedHosts: MailEndpoint.allowedHosts)
    private var credentials: MoodleCredentials?
    private var token: String?
    private var rejection: MoodleError?
    private var loginTask: Task<Bootstrap, Error>?
    private var lastBootstrap: Bootstrap?

    func use(_ credentials: MoodleCredentials?) async {
        guard credentials != self.credentials else { return }
        self.credentials = credentials
        token = nil
        rejection = nil
        lastBootstrap = nil
        await http.clearCookies()
    }

    // MARK: Session

    /// Ouvre (ou rouvre) la session et renvoie les dossiers.
    func connect() async throws -> Bootstrap {
        token = nil
        return try await login()
    }

    private func login() async throws -> Bootstrap {
        if let loginTask { return try await loginTask.value }
        let task = Task { try await self.performLogin() }
        loginTask = task
        defer { loginTask = nil }
        return try await task.value
    }

    private func performLogin() async throws -> Bootstrap {
        if let rejection { throw rejection }
        guard let credentials, !credentials.username.isEmpty, !credentials.password.isEmpty else {
            throw MoodleError.noCredentials
        }
        var response = try await http.request(MailEndpoint.inbox)
        if response.url.host == MoodleEndpoint.casHost {
            do {
                response = try await CASLogin.complete(response, http: http, credentials: credentials)
            } catch let error as MoodleError {
                if case .rejected = error { rejection = error }
                throw error
            }
        }
        let html = response.text
        guard response.url.host == MailEndpoint.host, let env = MailParser.env(in: html),
              let requestToken = env["request_token"] as? String, !requestToken.isEmpty,
              env["mailboxes"] != nil else {
            throw MailError.unexpected("Connexion CAS réussie, mais le webmail n'a pas ouvert la boîte de réception (\(response.url.path), HTTP \(response.status)).")
        }
        token = requestToken
        let quota = env["quota"] as? [String: Any]
        let bootstrap = Bootstrap(folders: MailParser.folders(env: env),
                                  quotaPercent: JSONValue.int(quota?["percent"]),
                                  quotaText: (quota?["title"] as? String).map(MailText.plain))
        lastBootstrap = bootstrap
        return bootstrap
    }

    private func ensureSession() async throws {
        if token == nil { _ = try await login() }
    }

    // MARK: Requêtes

    private enum Outcome {
        case json([String: Any])
        case expired
    }

    /// Action AJAX : renvoie le JSON, en se reconnectant une fois si la session a expiré.
    private func remote(_ query: [(String, String)], form: [(String, String)]? = nil) async throws -> [String: Any] {
        try await ensureSession()
        for attempt in 0..<2 {
            switch try await remoteOnce(query, form: form) {
            case .json(let json):
                return json
            case .expired where attempt == 0:
                token = nil
                _ = try await login()
            case .expired:
                break
            }
        }
        throw MailError.expired
    }

    private func remoteOnce(_ query: [(String, String)], form: [(String, String)]?) async throws -> Outcome {
        let url = MailEndpoint.url([("_task", "mail")] + query + [("_remote", "1")])
        let response: MoodleResponse
        if let form {
            response = try await http.request(url, method: "POST", body: MoodleForm.encode(form + [("_token", token ?? "")]),
                                              contentType: "application/x-www-form-urlencoded", headers: ajaxHeaders)
        } else {
            response = try await http.request(url, headers: ajaxHeaders)
        }
        return outcome(of: response)
    }

    private var ajaxHeaders: [String: String] {
        ["X-Roundcube-Request": token ?? "", "X-Requested-With": "XMLHttpRequest"]
    }

    private func outcome(of response: MoodleResponse) -> Outcome {
        guard response.url.host == MailEndpoint.host, response.status != 401, response.status != 403,
              let json = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else { return .expired }
        let exec = json["exec"] as? String ?? ""
        if exec.contains("session_error") || exec.contains("_task=login") { return .expired }
        return .json(json)
    }

    /// Page HTML (aperçu, rédaction), avec reconnexion si le CAS ou Roundcube la refuse.
    private func page(_ query: [(String, String)]) async throws -> MoodleResponse {
        try await ensureSession()
        for attempt in 0..<2 {
            let response = try await http.request(MailEndpoint.url(query))
            let expired = response.url.host != MailEndpoint.host
                || response.text.contains("\"task\":\"login\"")
                || response.url.query?.contains("_task=login") == true
            if !expired { return response }
            if attempt == 0 {
                token = nil
                _ = try await login()
            }
        }
        throw MailError.expired
    }

    private static func check(_ json: [String: Any]) throws {
        let exec = json["exec"] as? String ?? ""
        for call in MailParser.calls(in: exec) where call.name == "display_message" {
            if (call.args[safe: 1] as? String) == "error" {
                throw MailError.server(MailText.plain(call.args.first as? String ?? "Le webmail a refusé l'opération."))
            }
        }
    }

    // MARK: Lecture

    func list(mailbox: String, page: Int, query: String?, searchID: String?) async throws -> MailListPage {
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let json: [String: Any]
        if !trimmed.isEmpty, searchID == nil {
            json = try await remote([("_action", "search"), ("_q", trimmed), ("_headers", "subject,from,to,cc"),
                                     ("_mbox", mailbox), ("_filter", "ALL"), ("_scope", "base")])
        } else {
            var params = [("_action", "list"), ("_mbox", mailbox), ("_page", String(page))]
            if !trimmed.isEmpty, let searchID { params.append(("_search", searchID)) }
            json = try await remote(params)
        }
        try Self.check(json)
        return MailParser.listPage(json, mailbox: mailbox, searchID: trimmed.isEmpty ? nil : searchID)
    }

    func unreadCounts() async throws -> [String: Int] {
        let json = try await remote([("_action", "getunread")])
        return MailParser.unreadCounts(exec: json["exec"] as? String ?? "")
    }

    /// Ouvre un message (Roundcube le marque comme lu).
    func message(uid: Int, mailbox: String, allowRemote: Bool) async throws -> MailMessage {
        var query = [("_task", "mail"), ("_action", "preview"), ("_uid", String(uid)), ("_mbox", mailbox), ("_framed", "1")]
        if allowRemote { query.append(("_safe", "1")) }
        let response = try await page(query)
        guard response.status == 200 else {
            throw MailError.unexpected("Message introuvable (HTTP \(response.status)). Il a peut-être été déplacé.")
        }
        return MailParser.message(html: response.text, uid: uid, mailbox: mailbox, safe: allowRemote)
    }

    /// Ressource interne au message (image intégrée, icône) — servie au lecteur par un schéma d'URL privé.
    func resource(pathAndQuery: String) async throws -> (data: Data, mimeType: String) {
        guard let url = URL(string: pathAndQuery, relativeTo: MailEndpoint.base)?.absoluteURL,
              url.host == MailEndpoint.host, url.path.hasPrefix(MailEndpoint.base.path) else {
            throw MailError.unexpected("Ressource refusée.")
        }
        try await ensureSession()
        let response = try await http.request(url)
        guard response.status == 200, response.url.host == MailEndpoint.host else {
            throw MailError.unexpected("Ressource indisponible (HTTP \(response.status)).")
        }
        return (response.body, response.mimeType)
    }

    /// Télécharge une pièce jointe dans un fichier temporaire portant son nom.
    func downloadAttachment(uid: Int, mailbox: String, attachment: MailAttachment) async throws -> URL {
        try await ensureSession()
        let url = MailEndpoint.url([("_task", "mail"), ("_action", "get"), ("_uid", String(uid)), ("_mbox", mailbox),
                                    ("_part", attachment.part), ("_download", "1"), ("_token", token ?? "")])
        let download = try await http.download(url)
        guard download.status == 200, download.url.host == MailEndpoint.host else {
            try? FileManager.default.removeItem(at: download.fileURL)
            throw MailError.unexpected("Téléchargement refusé (HTTP \(download.status)).")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mail-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safeName = attachment.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let target = folder.appendingPathComponent(safeName.isEmpty ? "piece-jointe" : safeName)
        try FileManager.default.moveItem(at: download.fileURL, to: target)
        return target
    }

    func autocomplete(_ text: String) async throws -> [String] {
        let json = try await remote([("_action", "autocomplete"), ("_search", text), ("_reqid", String(Int(Date.now.timeIntervalSince1970)))])
        for call in MailParser.calls(in: json["exec"] as? String ?? "") where call.name == "ksearch_query_results" {
            let entries = call.args.first as? [Any] ?? []
            return entries.compactMap { entry in
                if let dict = entry as? [String: Any] { return (dict["name"] as? String).map(MailText.decodeEntities) }
                return (entry as? String).map(MailText.decodeEntities)
            }
        }
        return []
    }

    // MARK: Actions

    enum Flag: String, Sendable { case read, unread, flagged, unflagged }

    func mark(uids: [Int], mailbox: String, flag: Flag) async throws {
        let json = try await remote([("_action", "mark")],
                                    form: [("_uid", Self.uidList(uids)), ("_flag", flag.rawValue), ("_mbox", mailbox)])
        try Self.check(json)
    }

    func move(uids: [Int], from mailbox: String, to target: String) async throws {
        let json = try await remote([("_action", "move")],
                                    form: [("_uid", Self.uidList(uids)), ("_mbox", mailbox), ("_target_mbox", target)])
        try Self.check(json)
    }

    /// Suppression définitive (dans la corbeille ou les indésirables uniquement : ailleurs, on déplace vers la corbeille).
    func deletePermanently(uids: [Int], mailbox: String) async throws {
        let json = try await remote([("_action", "delete")], form: [("_uid", Self.uidList(uids)), ("_mbox", mailbox)])
        try Self.check(json)
    }

    private static func uidList(_ uids: [Int]) -> String {
        uids.map(String.init).joined(separator: ",")
    }

    // MARK: Rédaction

    func compose(_ mode: MailComposeMode) async throws -> MailDraft {
        var query = [("_task", "mail"), ("_action", "compose")]
        switch mode {
        case .new(let to, let subject):
            if !to.isEmpty { query.append(("_to", to)) }
            if !subject.isEmpty { query.append(("_subject", subject)) }
        case .reply(let uid, let mailbox):
            query += [("_reply_uid", String(uid)), ("_mbox", mailbox)]
        case .replyAll(let uid, let mailbox):
            query += [("_reply_uid", String(uid)), ("_mbox", mailbox), ("_all", "all")]
        case .forward(let uid, let mailbox):
            query += [("_forward_uid", String(uid)), ("_mbox", mailbox)]
        case .draft(let uid, let mailbox):
            query += [("_draft_uid", String(uid)), ("_mbox", mailbox)]
        }
        let response = try await page(query)
        guard let draft = MailParser.draft(html: response.text, mode: mode) else {
            throw MailError.unexpected("Le webmail n'a pas ouvert de fenêtre de rédaction (HTTP \(response.status)).")
        }
        return draft
    }

    /// Ajoute une pièce jointe à la session de rédaction.
    func attach(file: URL, composeID: String) async throws -> ComposeAttachment {
        try await ensureSession()
        let name = file.lastPathComponent
        let boundary = "----chps\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let bodyFile = FileManager.default.temporaryDirectory.appendingPathComponent("mail-upload-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: bodyFile) }

        FileManager.default.createFile(atPath: bodyFile.path, contents: nil)
        let handle = try FileHandle(forWritingTo: bodyFile)
        do {
            let quotedName = name.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
            var head = "--\(boundary)\r\nContent-Disposition: form-data; name=\"_token\"\r\n\r\n\(token ?? "")\r\n"
            head += "--\(boundary)\r\nContent-Disposition: form-data; name=\"_attachments[]\"; filename=\"\(quotedName)\"\r\n"
            head += "Content-Type: application/octet-stream\r\n\r\n"
            try handle.write(contentsOf: Data(head.utf8))
            let source = try FileHandle(forReadingFrom: file)
            defer { try? source.close() }
            while let chunk = try source.read(upToCount: 1 << 20), !chunk.isEmpty {
                try handle.write(contentsOf: chunk)
            }
            try handle.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }

        let uploadID = "upload\(Int(Date.now.timeIntervalSince1970 * 1000))"
        let url = MailEndpoint.url([("_task", "mail"), ("_action", "upload"), ("_id", composeID), ("_uploadid", uploadID),
                                    ("_from", "compose"), ("_remote", "1")])
        let response = try await http.upload(url, fromFile: bodyFile, contentType: "multipart/form-data; boundary=\(boundary)",
                                             headers: ajaxHeaders, timeout: 300)
        guard case .json(let json) = outcome(of: response) else { throw MailError.expired }
        try Self.check(json)
        for call in MailParser.calls(in: json["exec"] as? String ?? "") where call.name == "add2attachment_list" {
            guard let rawID = call.args.first as? String else { continue }
            let info = call.args[safe: 1] as? [String: Any] ?? [:]
            let label = (info["name"] as? String).map(MailText.plain) ?? name
            return ComposeAttachment(id: rawID.replacingOccurrences(of: "rcmfile", with: ""), name: label.isEmpty ? name : label)
        }
        throw MailError.unexpected("Le webmail n'a pas accepté « \(name) » (taille ou type refusés ?).")
    }

    func removeAttachment(id: String, composeID: String) async throws {
        let json = try await remote([("_action", "remove-attachment"), ("_id", composeID)], form: [("_file", "rcmfile\(id)")])
        try Self.check(json)
    }

    /// Envoie le message, ou l'enregistre dans « Brouillons ». Renvoie l'identifiant du brouillon le cas échéant.
    func send(_ draft: MailDraft, saveOnly: Bool) async throws -> String? {
        try await ensureSession()
        let (message, isHTML) = Self.composeBody(draft)
        var fields: [(String, String)] = []
        for (name, value) in draft.formFields where !Self.overridden.contains(name) {
            fields.append((name, value))
        }
        fields += [
            ("_token", token ?? ""), ("_task", "mail"), ("_action", "send"), ("_id", draft.composeID),
            ("_attachments", draft.attachments.map { "rcmfile\($0.id)" }.joined(separator: ",")),
            ("_from", draft.identityID), ("_to", draft.to), ("_cc", draft.cc), ("_bcc", draft.bcc),
            ("_subject", draft.subject), ("_draft_saveid", draft.draftSaveID), ("_draft", saveOnly ? "1" : ""),
            ("_is_html", isHTML ? "1" : "0"), ("_framed", "1"), ("_message", message),
        ]
        let url = MailEndpoint.url([("_task", "mail"), ("_unlock", "loading\(Int(Date.now.timeIntervalSince1970 * 1000))"),
                                    ("_framed", "1")])
        let response = try await http.request(url, method: "POST", body: MoodleForm.encode(fields),
                                              contentType: "application/x-www-form-urlencoded", timeout: 120)
        guard response.url.host == MailEndpoint.host else { throw MailError.expired }
        switch MailParser.sendOutcome(html: response.text, draft: saveOnly) {
        case .success(let id): return id
        case .failure(let error): throw error
        }
    }

    private static let overridden: Set<String> = [
        "_token", "_task", "_action", "_id", "_attachments", "_from", "_to", "_cc", "_bcc", "_subject",
        "_draft_saveid", "_draft", "_is_html", "_framed", "_message", "editorSelector",
    ]

    static func composeBody(_ draft: MailDraft) -> (String, Bool) {
        if draft.quoteIsHTML {
            let quote = draft.quote.isEmpty ? "" : "<br>" + draft.quote
            return ("<div>" + MailText.html(fromText: draft.body) + quote + "</div>", true)
        }
        return (draft.quote.isEmpty ? draft.body : draft.body + "\n\n" + draft.quote, false)
    }
}
