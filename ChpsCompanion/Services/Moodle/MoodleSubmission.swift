import CryptoKit
import Foundation

/// Dépôt de devoir en deux temps (portage de `src/submission.ts`) :
/// `prepareSubmission` contrôle tout sans rien envoyer ; `submit` n'envoie que ce qui a été présenté,
/// après avoir revérifié que ni les fichiers ni le dépôt en ligne n'ont changé entre-temps.
extension MoodleClient {

    struct FileManagerInfo: Sendable {
        let itemID: Int
        let list: [MoodleRemoteFile]
        let maxBytes: Int
        let maxFiles: Int
        let clientID: String
        let acceptedTypes: [String]
        let contextID: Int
        let areaMaxBytes: Int
        let author: String
    }

    struct SubmissionForm: Sendable {
        var fields: [(String, String)]
        let manager: FileManagerInfo
        let uploadRepo: String
        let statement: String
        let notice: String

        func value(_ name: String) -> String? { fields.first { $0.0 == name }?.1 }

        mutating func set(_ name: String, _ value: String) {
            if let index = fields.firstIndex(where: { $0.0 == name }) {
                fields[index].1 = value
            } else {
                fields.append((name, value))
            }
        }
    }

    // MARK: Préparation

    func prepareSubmission(assignment: URL, files paths: [URL], mode: MoodleSubmissionMode) async throws -> MoodleSubmissionPlan {
        let id = try Self.assignmentID(from: assignment)
        guard !paths.isEmpty else { throw MoodleError.refused("Choisis au moins un fichier à déposer.") }
        guard paths.count <= 20 else { throw MoodleError.refused("20 fichiers au maximum par dépôt.") }

        let page = try await page(path: "/mod/assign/view.php?id=\(id)")
        let title = page.title.replacingOccurrences(of: #" \| URCA$"#, with: "", options: .regularExpression)
        let form = try await readForm(id)
        let files = try paths.map(Self.inspect)
        let existing = form.manager.list
        try Self.check(files, existing: existing, manager: form.manager, mode: mode)

        let datesNode = page.first("//*[@data-region='activity-dates'] | //*[\(HTML.cls("activity-dates"))]")
        var dates = page.nodes("./div", in: datesNode).map { page.text($0) }.filter { !$0.isEmpty }
        if dates.isEmpty, datesNode != nil { dates = [page.text(datesNode)].filter { !$0.isEmpty } }

        return MoodleSubmissionPlan(
            assignmentID: id,
            title: title,
            pageURL: Self.moodleURL("/mod/assign/view.php?id=\(id)"),
            dates: dates,
            status: page.keyValueRows(page.first("//*[\(HTML.cls("submissionstatustable"))]")),
            mode: mode,
            files: files,
            existing: existing,
            existingFingerprint: Self.fingerprint(existing),
            statement: form.statement,
            notice: form.notice
        )
    }

    // MARK: Envoi

    func submit(_ plan: MoodleSubmissionPlan, acceptStatement: Bool) async throws -> MoodleSubmissionResult {
        guard !plan.isExpired else {
            throw MoodleError.refused("Récapitulatif expiré (15 min). Rien n'a été envoyé : vérifie à nouveau.")
        }
        if !plan.statement.isEmpty && !acceptStatement {
            throw MoodleError.refused("Rien n'a été envoyé. Accepte d'abord la déclaration : « \(plan.statement) »")
        }
        let current = try plan.files.map { try Self.inspect($0.url) }
        if zip(current, plan.files).contains(where: { $0.sha256 != $1.sha256 }) {
            throw MoodleError.refused("Un fichier a changé depuis le récapitulatif. Rien n'a été envoyé : vérifie à nouveau.")
        }
        var form = try await readForm(plan.assignmentID)
        if Self.fingerprint(form.manager.list) != plan.existingFingerprint || form.statement != plan.statement {
            throw MoodleError.refused("Le dépôt a changé sur Moodle depuis le récapitulatif. Rien n'a été envoyé : vérifie à nouveau.")
        }

        // Jusqu'ici tout se passe dans une zone de brouillon privée : une erreur laisse le rendu intact.
        try await fillDraft(form, files: current, mode: plan.mode)

        if !form.statement.isEmpty { form.set("submissionstatement", "1") }
        form.set("submitbutton", "Enregistrer")
        let link = "/mod/assign/view.php?id=\(plan.assignmentID)"
        var refusal = ""
        do {
            let reply = try await post("/mod/assign/view.php", fields: form.fields)
            let alerts = reply.nodes(".//*[\(HTML.cls("invalid-feedback"))] | .//*[\(HTML.cls("alert-danger"))] | .//*[\(HTML.cls("errormessage"))]",
                                     in: reply.main ?? reply.document)
            refusal = alerts.map { reply.text($0) }.filter { !$0.isEmpty }.joined(separator: " ")
        } catch {
            throw MoodleError.unexpected("État incertain : l'enregistrement a été demandé mais la réponse est illisible (\(error.localizedDescription)). Vérifie la page du devoir avant toute nouvelle tentative.")
        }

        // La preuve du dépôt est la page relue, pas la réponse au formulaire.
        let page = try await page(path: link)
        let table = page.first("//*[\(HTML.cls("submissionstatustable"))]")
        let online = page.nodes(".//a[contains(@href, 'assignsubmission_file')]/@href", in: table).compactMap { node -> String? in
            guard let href = node.stringValue, let url = URL(string: href, relativeTo: MoodleEndpoint.origin) else { return nil }
            let last = url.lastPathComponent
            return (last.removingPercentEncoding ?? last).precomposedStringWithCanonicalMapping
        }
        let missing = current.filter { !online.contains($0.name.precomposedStringWithCanonicalMapping) }
        if !missing.isEmpty {
            throw MoodleError.unexpected("Dépôt NON confirmé : \(missing.map(\.name).joined(separator: ", ")) n'apparaît pas sur Moodle.\(refusal.isEmpty ? "" : " Message du site : \(refusal)") Ouvre la page du devoir pour vérifier.")
        }
        let tableText = page.text(table)
        let isDraft = page.first("//form//input[@name='action' and @value='submit']") != nil
            || tableText.range(of: "Brouillon", options: .caseInsensitive) != nil
        clearCache()
        return MoodleSubmissionResult(isDraft: isDraft, pageURL: Self.moodleURL(link), status: page.keyValueRows(table))
    }

    // MARK: Formulaire de dépôt

    func readForm(_ id: Int) async throws -> SubmissionForm {
        try Self.parseForm(try await page(path: "/mod/assign/view.php?id=\(id)&action=editsubmission"))
    }

    static func parseForm(_ page: MoodlePage) throws -> SubmissionForm {
        guard let form = page.first("//form[.//input[@name='action' and @value='savesubmission']]") else {
            let reason = page.text(page.first(".//*[\(HTML.cls("alert"))] | .//*[\(HTML.cls("errormessage"))] | .//*[\(HTML.cls("submissionstatustable"))]",
                                              in: page.main ?? page.document))
            throw MoodleError.refused("Ce devoir n'accepte pas de dépôt actuellement.\(reason.isEmpty ? "" : " \(String(reason.prefix(400)))")")
        }
        let itemID = HTML.attribute("value", of: page.first(".//input[@name='files_filemanager']", in: form))
        guard let json = HTML.jsonObject(after: "form_filemanager.init(Y, {", in: page.html),
              let manager = Self.fileManager(from: json),
              String(manager.itemID) == itemID else {
            throw MoodleError.refused("Ce devoir n'accepte pas de fichier, ou son formulaire a changé.")
        }
        guard let uploadRepo = page.html.firstMatch(of: #/"id":"?(\d+)"?,"name":"[^"]*","type":"upload"/#).map({ String($0.output.1) }) else {
            throw MoodleError.refused("L'envoi de fichiers n'est pas disponible sur ce formulaire.")
        }

        var fields: [(String, String)] = []
        for element in page.elements(".//input[@name] | .//textarea[@name] | .//select[@name]", in: form) {
            guard let name = element.attribute(forName: "name")?.stringValue else { continue }
            switch element.name?.lowercased() {
            case "input":
                let type = element.attribute(forName: "type")?.stringValue?.lowercased() ?? "text"
                if ["submit", "button", "file", "image", "reset"].contains(type) || name == "submissionstatement" { continue }
                if type == "checkbox" || type == "radio" {
                    guard element.attribute(forName: "checked") != nil else { continue }
                    fields.append((name, element.attribute(forName: "value")?.stringValue ?? "on"))
                } else {
                    fields.append((name, element.attribute(forName: "value")?.stringValue ?? ""))
                }
            case "textarea":
                fields.append((name, element.stringValue ?? ""))
            case "select":
                let options = page.elements(".//option", in: element)
                let selected = options.filter { $0.attribute(forName: "selected") != nil }
                let multiple = element.attribute(forName: "multiple") != nil
                let chosen = selected.isEmpty && !multiple ? Array(options.prefix(1)) : selected
                for option in chosen {
                    fields.append((name, option.attribute(forName: "value")?.stringValue ?? MoodleText.collapse(option.stringValue ?? "")))
                }
            default:
                continue
            }
        }

        var statement = ""
        if let box = page.first(".//input[@type='checkbox'][@name='submissionstatement']", in: form) {
            let container = page.first("ancestor::*[\(HTML.cls("fitem")) or \(HTML.cls("form-group")) or \(HTML.cls("form-check"))][1]", in: box)
            statement = page.text(container)
            if statement.isEmpty { statement = "Déclaration sur l'honneur" }
        }
        let mainText = page.text(page.main)
        let notice = mainText.firstMatch(of: #/L.ensemble des fichiers envoyés seront soumis[^.]*\.?/#).map { String($0.output) } ?? ""
        return SubmissionForm(fields: fields, manager: manager, uploadRepo: uploadRepo, statement: statement, notice: notice)
    }

    private static func fileManager(from json: [String: Any]) -> FileManagerInfo? {
        guard let itemID = JSONValue.int(json["itemid"]) else { return nil }
        let list = JSONValue.dictionaries(json["list"]).map {
            MoodleRemoteFile(filename: JSONValue.string($0["filename"]) ?? "",
                             filepath: JSONValue.string($0["filepath"]) ?? "/",
                             size: JSONValue.int($0["size"]) ?? 0)
        }
        let types: [String] = switch json["accepted_types"] {
        case let array as [Any]: array.compactMap { JSONValue.string($0) }
        case let single as String: [single]
        default: []
        }
        return FileManagerInfo(
            itemID: itemID,
            list: list,
            maxBytes: JSONValue.int(json["maxbytes"]) ?? 0,
            maxFiles: JSONValue.int(json["maxfiles"]) ?? 0,
            clientID: JSONValue.string(json["client_id"]) ?? "",
            acceptedTypes: types.filter { !$0.isEmpty && $0 != "*" }.map { $0.lowercased() },
            contextID: JSONValue.int((json["context"] as? [String: Any])?["id"]) ?? 0,
            areaMaxBytes: JSONValue.int(json["areamaxbytes"]) ?? -1,
            author: JSONValue.string(json["author"]) ?? ""
        )
    }

    /// Remplit la zone de brouillon et vérifie qu'elle contient exactement ce qui est attendu.
    private func fillDraft(_ form: SubmissionForm, files: [MoodleLocalFile], mode: MoodleSubmissionMode) async throws {
        let manager = form.manager
        let base: [(String, String)] = [
            ("sesskey", form.value("sesskey") ?? currentSesskey),
            ("itemid", String(manager.itemID)),
            ("client_id", manager.clientID),
        ]
        if mode == .replace {
            for old in manager.list {
                _ = try await postJSON("/repository/draftfiles_ajax.php?action=delete",
                                       fields: base + [("filepath", old.filepath), ("filename", old.filename)])
            }
        }
        for file in files {
            var fields = base + [
                ("repo_id", form.uploadRepo), ("env", "filemanager"), ("savepath", "/"), ("title", file.name),
                ("author", manager.author), ("license", "unknown"), ("ctx_id", String(manager.contextID)),
                ("maxbytes", String(manager.maxBytes)), ("areamaxbytes", String(manager.areaMaxBytes)),
            ]
            for type in manager.acceptedTypes.isEmpty ? ["*"] : manager.acceptedTypes {
                fields.append(("accepted_types[]", type))
            }
            let boundary = "ChpsCompanion-\(UUID().uuidString)"
            let body = try Self.multipartBody(fields: fields, file: file, fieldName: "repo_upload_file", boundary: boundary)
            defer { try? FileManager.default.removeItem(at: body) }
            let reply = try await postMultipart("/repository/repository_ajax.php?action=upload", bodyFile: body, boundary: boundary)
            if reply["error"] != nil || reply["event"] != nil {
                let reason = JSONValue.string(reply["error"]) ?? "un fichier du même nom existe déjà"
                throw MoodleError.refused("Envoi de \(file.name) refusé : \(reason). Le rendu en ligne n'a pas été modifié.")
            }
        }
        let listing = try await postJSON("/repository/draftfiles_ajax.php?action=list", fields: base + [("filepath", "/")])
        let list = JSONValue.dictionaries(listing["list"]).map {
            (name: (JSONValue.string($0["filename"]) ?? "").precomposedStringWithCanonicalMapping, size: JSONValue.int($0["size"]) ?? -1)
        }
        let expected = (mode == .add ? manager.list.map { ($0.filename, $0.size) } : []) + files.map { ($0.name, $0.size) }
        let same = list.count == expected.count && expected.allSatisfy { name, size in
            list.contains { $0.name == name.precomposedStringWithCanonicalMapping && $0.size == size }
        }
        if !same {
            let received = list.map(\.name).joined(separator: ", ")
            throw MoodleError.unexpected("Les fichiers reçus par Moodle ne correspondent pas (\(received.isEmpty ? "aucun" : received)). Le rendu en ligne n'a pas été modifié.")
        }
    }

    // MARK: Fichiers locaux

    static func assignmentID(from url: URL) throws -> Int {
        let checked = try readable(url)
        let id = URLComponents(url: checked, resolvingAgainstBaseURL: true)?.queryItems?.first { $0.name == "id" }?.value.flatMap(Int.init)
        guard checked.path == "/mod/assign/view.php", let id, id > 0 else {
            throw MoodleError.refused("Ce lien n'est pas celui d'un devoir Moodle (/mod/assign/view.php?id=…).")
        }
        return id
    }

    static func inspect(_ url: URL) throws -> MoodleLocalFile {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true else {
            throw MoodleError.refused("Fichier introuvable (un dossier doit d'abord être compressé en ZIP) : \(url.lastPathComponent)")
        }
        let size = values?.fileSize ?? 0
        guard size > 0 else { throw MoodleError.refused("Fichier vide : \(url.lastPathComponent)") }
        let name = url.lastPathComponent
        guard !name.hasPrefix(".") else { throw MoodleError.refused("Fichier caché refusé : \(name)") }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return MoodleLocalFile(url: url, name: name, size: size, sha256: digest)
    }

    static func check(_ files: [MoodleLocalFile], existing: [MoodleRemoteFile], manager: FileManagerInfo,
                      mode: MoodleSubmissionMode) throws {
        let names = files.map { $0.name.lowercased() }
        if Set(names).count != names.count { throw MoodleError.refused("Deux fichiers portent le même nom.") }
        let kept = mode == .add ? existing : []
        if let clash = kept.first(where: { names.contains($0.filename.lowercased()) }) {
            throw MoodleError.refused("\(clash.filename) est déjà déposé. Choisis « Remplacer tout » ou renomme le fichier.")
        }
        if manager.maxFiles > 0 && kept.count + files.count > manager.maxFiles {
            throw MoodleError.refused("Ce devoir accepte \(manager.maxFiles) fichier(s) au maximum (\(kept.count) déjà déposé(s), \(files.count) à envoyer).")
        }
        for file in files {
            if manager.maxBytes > 0 && file.size > manager.maxBytes {
                throw MoodleError.refused("\(file.name) dépasse la taille maximale (\(human(file.size)) pour \(human(manager.maxBytes))).")
            }
            let ext = "." + (file.name as NSString).pathExtension.lowercased()
            if !manager.acceptedTypes.isEmpty && !manager.acceptedTypes.contains(ext) {
                throw MoodleError.refused("\(file.name) : format refusé. Formats acceptés : \(manager.acceptedTypes.joined(separator: ", ")).")
            }
        }
    }

    static func fingerprint(_ files: [MoodleRemoteFile]) -> String {
        files.map { "\($0.filepath)|\($0.filename)|\($0.size)" }.sorted().joined(separator: "\n")
    }

    static func human(_ bytes: Int) -> String {
        bytes < 1024 * 1024
            ? "\(max(1, Int((Double(bytes) / 1024).rounded()))) Ko"
            : String(format: "%.1f Mo", Double(bytes) / 1024 / 1024)
    }

    /// Écrit le corps multipart sur disque (le fichier est recopié par blocs, jamais chargé en entier).
    private static func multipartBody(fields: [(String, String)], file: MoodleLocalFile, fieldName: String,
                                      boundary: String) throws -> URL {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("moodle-upload-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let writer = try FileHandle(forWritingTo: output)
        defer { try? writer.close() }

        func quoted(_ text: String) -> String {
            text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "%22")
                .replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        }
        for (name, value) in fields {
            try writer.write(contentsOf: Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(quoted(name))\"\r\n\r\n\(value)\r\n".utf8))
        }
        try writer.write(contentsOf: Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(quoted(file.name))\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))

        let access = file.url.startAccessingSecurityScopedResource()
        defer { if access { file.url.stopAccessingSecurityScopedResource() } }
        let reader = try FileHandle(forReadingFrom: file.url)
        defer { try? reader.close() }
        while let chunk = try reader.read(upToCount: 1 << 20), !chunk.isEmpty {
            try writer.write(contentsOf: chunk)
        }
        try writer.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
        return output
    }
}
