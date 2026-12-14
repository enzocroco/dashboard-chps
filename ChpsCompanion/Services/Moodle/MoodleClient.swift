import Foundation

/// Client du Moodle de l'URCA (cours.univ-reims.fr), connecté par le CAS.
///
/// Portage Swift natif du serveur MCP https://github.com/Lappom/urca-moodle-mcp :
/// l'API mobile étant désactivée sur ce site, on se connecte comme un navigateur (CAS),
/// on garde la session en mémoire, puis on appelle les fonctions AJAX internes du site ou on lit ses pages.
/// Toutes les opérations réseau et l'analyse HTML vivent dans cet acteur.
actor MoodleClient {
    private static let cacheLifetime: TimeInterval = 5 * 60
    private static let maxDownloadBytes = 500 * 1024 * 1024

    private var http = MoodleHTTP()
    private var credentials: MoodleCredentials?
    private var sesskey = ""
    private var loginTask: Task<Void, Error>?
    /// Un refus du CAS est définitif pour ces identifiants : réessayer risquerait de bloquer le compte.
    private var rejection: MoodleError?
    private var cache: [String: (date: Date, value: any Sendable)] = [:]

    enum Attempt<T> {
        case done(T)
        case expired
    }

    // MARK: Identifiants & session

    /// Change d'identifiants : nouvelle session, cache vidé, refus éventuel oublié.
    func use(_ credentials: MoodleCredentials?) {
        self.credentials = credentials
        sesskey = ""
        rejection = nil
        loginTask?.cancel()
        loginTask = nil
        http = MoodleHTTP()
        cache.removeAll()
    }

    func clearCache() {
        cache.removeAll()
    }

    /// Connexion partagée : des appels simultanés n'en déclenchent qu'une.
    func ensureLogin() async throws {
        if let rejection { throw rejection }
        if !sesskey.isEmpty { return }
        if let loginTask {
            try await loginTask.value
            return
        }
        let task = Task { try await self.performLogin() }
        loginTask = task
        defer { if loginTask == task { loginTask = nil } }
        try await task.value
    }

    private func performLogin() async throws {
        guard let credentials, !credentials.username.isEmpty, !credentials.password.isEmpty else {
            throw MoodleError.noCredentials
        }
        await http.clearCookies()
        var response = try await http.request(MoodleEndpoint.loginURL)

        if response.url.host == MoodleEndpoint.casHost {
            let page = try MoodlePage(url: response.url, data: response.body)
            guard let form = page.first("//form[@id='fm1']") else {
                throw MoodleError.unexpected("Formulaire CAS introuvable : la page de connexion a changé.")
            }
            var fields: [(String, String)] = []
            for input in page.elements(".//input[@type='hidden'][@name]", in: form) {
                guard let name = input.attribute(forName: "name")?.stringValue else { continue }
                fields.append((name, input.attribute(forName: "value")?.stringValue ?? ""))
            }
            guard fields.contains(where: { $0.0 == "execution" }) else {
                throw MoodleError.unexpected("Formulaire CAS introuvable : la page de connexion a changé.")
            }
            fields.append(("username", credentials.username))
            fields.append(("password", credentials.password))
            let action = HTML.attribute("action", of: form) ?? "login"
            guard let target = URL(string: action, relativeTo: response.url)?.absoluteURL else {
                throw MoodleError.unexpected("Adresse du formulaire CAS invalide.")
            }
            response = try await http.request(target, method: "POST", body: MoodleForm.encode(fields),
                                              contentType: "application/x-www-form-urlencoded")

            if response.url.host == MoodleEndpoint.casHost {
                let error: MoodleError
                if response.status == 401 {
                    error = .rejected("Le CAS a refusé l'identifiant ou le mot de passe. Vérifie-les dans Réglages → Moodle.")
                } else {
                    let refused = try? MoodlePage(url: response.url, data: response.body)
                    let title = refused.map { $0.text($0.first("//h1 | //h2 | //title")) } ?? ""
                    error = .rejected("Le CAS demande une étape supplémentaire (double authentification, mot de passe expiré…)\(title.isEmpty ? "" : " : « \(title) »"). Connecte-toi une fois dans ton navigateur.")
                }
                rejection = error
                throw error
            }
        }

        let html = response.text
        guard let key = HTML.sesskey(in: html), !HTML.isLoggedOut(url: response.url, html: html) else {
            throw MoodleError.unexpected("Connexion CAS réussie mais Moodle n'a pas ouvert de session (\(response.url.path), HTTP \(response.status)).")
        }
        sesskey = key
    }

    /// Vérifie les identifiants (équivalent de `npm run check`).
    func check() async throws {
        sesskey = ""
        try await ensureLogin()
    }

    /// Exécute une requête connectée ; si la session a expiré, se reconnecte une seule fois.
    private func withSession<T>(_ run: () async throws -> Attempt<T>) async throws -> T {
        for _ in 0..<2 {
            try await ensureLogin()
            let used = sesskey
            switch try await run() {
            case .done(let value): return value
            case .expired: if sesskey == used { sesskey = "" }
            }
        }
        throw MoodleError.expired
    }

    private func cached<T: Sendable>(_ key: String, _ load: () async throws -> T) async throws -> T {
        if let hit = cache[key], Date.now.timeIntervalSince(hit.date) < Self.cacheLifetime, let value = hit.value as? T {
            return value
        }
        let value = try await load()
        cache[key] = (.now, value)
        return value
    }

    // MARK: Primitives

    /// Page HTML de Moodle.
    func page(_ url: URL) async throws -> MoodlePage {
        try await withSession {
            let response = try await http.request(url)
            if HTML.isLoggedOut(url: response.url, html: response.isHTML ? response.text : "") { return .expired }
            guard response.isHTML else {
                throw MoodleError.refused("Ce lien mène à un fichier (\(response.mimeType)), pas à une page.")
            }
            let page = try MoodlePage(url: response.url, data: response.body)
            guard response.isOK else {
                let message = page.text(page.first("//*[\(HTML.cls("errormessage"))] | //*[\(HTML.cls("alert-danger"))]"))
                throw MoodleError.http(response.status, message.isEmpty ? nil : message)
            }
            return .done(page)
        }
    }

    func page(path: String) async throws -> MoodlePage {
        try await page(Self.moodleURL(path))
    }

    /// Fonction AJAX interne de Moodle (celles qu'utilise le site lui-même).
    func ajax(_ method: String, _ args: [String: Any]) async throws -> Any {
        let payload = try JSONSerialization.data(withJSONObject: [["index": 0, "methodname": method, "args": args]])
        return try await withSession {
            var components = URLComponents(string: "https://\(MoodleEndpoint.moodleHost)/lib/ajax/service.php")!
            components.queryItems = [URLQueryItem(name: "sesskey", value: sesskey), URLQueryItem(name: "info", value: method)]
            let response = try await http.request(components.url!, method: "POST", body: payload,
                                                  contentType: "application/json")
            guard let json = try? JSONSerialization.jsonObject(with: response.body) else {
                if HTML.isLoggedOut(url: response.url, html: response.text) { return .expired }
                throw MoodleError.unexpected("Moodle (\(method)) : réponse illisible (HTTP \(response.status)).")
            }
            let reply = (json as? [[String: Any]])?.first ?? (json as? [String: Any])
            let failed: Bool = switch reply?["error"] {
            case let flag as Bool: flag
            case let text as String: !text.isEmpty
            default: false
            }
            guard let reply, !failed else {
                let exception = reply?["exception"] as? [String: Any]
                let code = JSONValue.string(exception?["errorcode"]) ?? JSONValue.string(reply?["errorcode"]) ?? ""
                if ["servicerequireslogin", "invalidsesskey", "requireloginerror"].contains(code) { return .expired }
                let message = JSONValue.string(exception?["message"]) ?? JSONValue.string(reply?["error"]) ?? "réponse vide"
                throw MoodleError.unexpected("Moodle (\(method)) : \(message)")
            }
            return .done(reply["data"] ?? NSNull())
        }
    }

    /// Envoie un formulaire. Jamais rejoué automatiquement : un envoi ne doit pas partir deux fois.
    func post(_ path: String, fields: [(String, String)]) async throws -> MoodlePage {
        let response = try await http.request(Self.moodleURL(path), method: "POST", body: MoodleForm.encode(fields),
                                              contentType: "application/x-www-form-urlencoded")
        if HTML.isLoggedOut(url: response.url, html: response.text) {
            throw MoodleError.unexpected("la session Moodle a expiré pendant l'envoi")
        }
        guard response.isOK else { throw MoodleError.http(response.status, nil) }
        return try MoodlePage(url: response.url, data: response.body)
    }

    /// Requête POST dont la réponse est du JSON (zone de brouillon des dépôts).
    func postJSON(_ path: String, fields: [(String, String)]) async throws -> [String: Any] {
        let response = try await http.request(Self.moodleURL(path), method: "POST", body: MoodleForm.encode(fields),
                                              contentType: "application/x-www-form-urlencoded", timeout: 60)
        return try Self.jsonReply(response)
    }

    func postMultipart(_ path: String, bodyFile: URL, boundary: String) async throws -> [String: Any] {
        let response = try await http.upload(Self.moodleURL(path), fromFile: bodyFile,
                                             contentType: "multipart/form-data; boundary=\(boundary)",
                                             timeout: 15 * 60)
        return try Self.jsonReply(response)
    }

    private static func jsonReply(_ response: MoodleResponse) throws -> [String: Any] {
        if let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] {
            return object
        }
        throw MoodleError.unexpected("Réponse inattendue de Moodle (HTTP \(response.status)). Le rendu en ligne n'a pas été modifié.")
    }

    var currentSesskey: String { sesskey }

    // MARK: Cours

    func courses(forceRefresh: Bool = false) async throws -> [MoodleCourse] {
        if forceRefresh { cache.removeValue(forKey: "courses") }
        return try await cached("courses") {
            let data = try await ajax("core_course_get_enrolled_courses_by_timeline_classification",
                                      ["classification": "all", "limit": 0, "offset": 0, "sort": "fullname"])
            let list = JSONValue.dictionaries((data as? [String: Any])?["courses"])
            return list.compactMap { course -> MoodleCourse? in
                guard let id = JSONValue.int(course["id"]) else { return nil }
                let hasProgress = JSONValue.bool(course["hasprogress"]) ?? false
                return MoodleCourse(
                    id: id,
                    fullName: MoodleText.plain(JSONValue.string(course["fullname"]) ?? ""),
                    shortName: MoodleText.plain(JSONValue.string(course["shortname"]) ?? ""),
                    category: MoodleText.plain(JSONValue.string(course["coursecategory"]) ?? ""),
                    progress: hasProgress ? (JSONValue.double(course["progress"]) ?? 0) / 100 : nil,
                    viewURL: JSONValue.url(course["viewurl"]) ?? Self.moodleURL("/course/view.php?id=\(id)")
                )
            }
        }
    }

    /// Sections et activités d'un cours.
    func courseContents(_ courseID: Int, forceRefresh: Bool = false) async throws -> [MoodleSection] {
        let key = "state:\(courseID)"
        if forceRefresh { cache.removeValue(forKey: key) }
        return try await cached(key) {
            let data = try await ajax("core_courseformat_get_state", ["courseid": courseID])
            guard let raw = data as? String,
                  let state = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] else {
                throw MoodleError.unexpected("Plan du cours illisible.")
            }
            return Self.sections(from: state)
        }
    }

    static func sections(from state: [String: Any]) -> [MoodleSection] {
        var modules: [String: MoodleModule] = [:]
        for cm in JSONValue.dictionaries(state["cm"]) {
            guard let id = JSONValue.string(cm["id"]) else { continue }
            modules[id] = MoodleModule(
                id: id,
                name: MoodleText.plain(JSONValue.string(cm["name"]) ?? ""),
                module: JSONValue.string(cm["module"]) ?? "",
                url: JSONValue.url(cm["url"]),
                isVisible: JSONValue.bool(cm["uservisible"]) ?? true,
                isCompleted: JSONValue.bool(cm["isoverallcomplete"]) ?? false
            )
        }
        let raw = JSONValue.dictionaries(state["section"])
        let built: [(parent: String?, section: MoodleSection)] = raw.compactMap { section in
            guard let id = JSONValue.string(section["id"]) else { return nil }
            let parent = JSONValue.string(section["parentsectionid"]).flatMap { $0.isEmpty ? nil : $0 }
            let list = (section["cmlist"] as? [Any] ?? []).compactMap { JSONValue.string($0) }
                .compactMap { modules[$0] }
                .filter { $0.module != "subsection" }
            return (parent, MoodleSection(
                id: id,
                title: MoodleText.plain(JSONValue.string(section["title"]) ?? ""),
                isVisible: JSONValue.bool(section["visible"]) ?? true,
                isSubsection: parent != nil,
                url: JSONValue.url(section["sectionurl"]),
                modules: list
            ))
        }
        // Les sous-sections suivent leur section parente.
        var ordered: [MoodleSection] = []
        let children = Dictionary(grouping: built.filter { $0.parent != nil }, by: { $0.parent! })
        for entry in built where entry.parent == nil {
            ordered.append(entry.section)
            ordered += (children[entry.section.id] ?? []).map(\.section)
        }
        let placed = Set(ordered.map(\.id))
        ordered += built.map(\.section).filter { !placed.contains($0.id) }
        return ordered
    }

    // MARK: Échéances

    func deadlines(days: Int = 60, pastDays: Int = 14) async throws -> [MoodleDeadline] {
        let now = Int(Date.now.timeIntervalSince1970)
        let data = try await ajax("core_calendar_get_action_events_by_timesort", [
            "timesortfrom": now - pastDays * 86_400,
            "timesortto": now + days * 86_400,
            "limitnum": 50,
        ])
        let events = JSONValue.dictionaries((data as? [String: Any])?["events"])
        return events.compactMap { event -> MoodleDeadline? in
            guard let id = JSONValue.int(event["id"]), let timestamp = JSONValue.double(event["timesort"]) else { return nil }
            let course = event["course"] as? [String: Any]
            let action = event["action"] as? [String: Any]
            let name = JSONValue.string(event["activityname"]) ?? JSONValue.string(event["name"]) ?? "Échéance"
            return MoodleDeadline(
                id: id,
                name: MoodleText.plain(name),
                dueDate: Date(timeIntervalSince1970: timestamp),
                module: JSONValue.string(event["modulename"]) ?? "",
                courseID: JSONValue.int(course?["id"]) ?? JSONValue.int(event["courseid"]),
                courseName: MoodleText.plain(JSONValue.string(course?["fullname"]) ?? ""),
                url: JSONValue.url(event["url"]) ?? JSONValue.url(action?["url"]),
                actionName: JSONValue.string(action?["name"]).map(MoodleText.plain)
            )
        }
        .sorted { $0.dueDate < $1.dueDate }
    }

    /// Devoirs non rendus dont Moodle ne connaît pas la date : ils n'apparaissent dans aucun calendrier.
    func undatedAssignments(forceRefresh: Bool = false) async throws -> [MoodleUndatedAssignment] {
        if forceRefresh { cache.removeValue(forKey: "undated") }
        return try await cached("undated") {
            let courses = try await courses()
            let perCourse = await Self.mapLimit(courses, limit: 4) { course in
                let sections = (try? await self.courseContents(course.id)) ?? []
                return sections.flatMap(\.modules)
                    .filter { $0.module == "assign" && $0.isVisible && $0.url != nil }
                    .map { (course, $0) }
            }
            let candidates = perCourse.flatMap { $0 }
            let checked = await Self.mapLimit(candidates, limit: 6) { course, module -> MoodleUndatedAssignment? in
                guard let url = module.url else { return nil }
                let state = await self.undatedState(of: url)
                guard state != .datedOrDone else { return nil }
                return MoodleUndatedAssignment(name: module.name, courseID: course.id, courseName: course.fullName,
                                               url: url, needsCheck: state == .unreadable)
            }
            return checked.compactMap { $0 }
        }
    }

    private enum UndatedState { case datedOrDone, undatedPending, unreadable }

    private func undatedState(of url: URL) async -> UndatedState {
        do {
            let page = try await page(url)
            let dates = page.text(page.first("//*[\(HTML.cls("activity-dates"))]"))
            let status = page.text(page.first("//*[\(HTML.cls("submissionstatustable"))]"))
            let dated = dates.contains("À rendre") || dates.contains("Due")
            let pending = status.contains(#/(?i)Aucun devoir n.a encore été remis|Brouillon|No submissions have been made/#)
            return !dated && pending ? .undatedPending : .datedOrDone
        } catch {
            return .unreadable
        }
    }

    // MARK: Notifications & notes

    func notifications(limit: Int = 20) async throws -> [MoodleNotification] {
        let data = try await ajax("message_popup_get_popup_notifications", ["useridto": 0, "limit": limit, "offset": 0])
        let list = JSONValue.dictionaries((data as? [String: Any])?["notifications"])
        return list.compactMap { item in
            guard let id = JSONValue.int(item["id"]) else { return nil }
            let body = MoodleText.collapse(JSONValue.string(item["fullmessage"]) ?? "")
            return MoodleNotification(
                id: id,
                subject: MoodleText.plain(JSONValue.string(item["subject"]) ?? ""),
                body: body.count > 600 ? String(body.prefix(600)) + "…" : body,
                date: Date(timeIntervalSince1970: JSONValue.double(item["timecreated"]) ?? 0),
                isRead: JSONValue.bool(item["read"]) ?? true,
                url: JSONValue.url(item["contexturl"])
            )
        }
    }

    /// Note globale de chaque cours (`courseID` lu dans le lien de la ligne).
    func gradeOverview() async throws -> [Int: String] {
        Self.parseGradeOverview(try await page(path: "/grade/report/overview/index.php"))
    }

    static func parseGradeOverview(_ page: MoodlePage) -> [Int: String] {
        var grades: [Int: String] = [:]
        for row in page.nodes("//table[@id='overview-grade']//tbody//tr") {
            guard let nameCell = page.first(".//*[\(HTML.cls("c0"))]", in: row),
                  let href = page.first(".//a/@href", in: nameCell)?.stringValue,
                  let id = URLComponents(string: href)?.queryItems?.first(where: { $0.name == "id" })?.value.flatMap(Int.init)
            else { continue }
            let grade = page.text(page.first(".//*[\(HTML.cls("c1"))]", in: row))
            grades[id] = grade.isEmpty ? "-" : grade
        }
        return grades
    }

    /// Détail des notes d'un cours.
    func courseGrades(_ courseID: Int) async throws -> [MoodleGradeLine] {
        Self.parseCourseGrades(try await page(path: "/grade/report/user/index.php?id=\(courseID)"))
    }

    static func parseCourseGrades(_ page: MoodlePage) -> [MoodleGradeLine] {
        let rows = page.nodes("//table[\(HTML.cls("user-grade"))]//tbody//tr[td[\(HTML.cls("column-grade"))]]")
        return rows.enumerated().compactMap { index, row in
            let header = page.text(page.first(".//*[\(HTML.cls("column-itemname"))]//*[\(HTML.cls("gradeitemheader"))]", in: row))
            let name = header.isEmpty ? page.text(page.first(".//*[\(HTML.cls("column-itemname"))]", in: row)) : header
            guard !name.isEmpty else { return nil }
            let grade = page.text(page.first("./td[\(HTML.cls("column-grade"))]", in: row))
            let range = page.text(page.first("./td[\(HTML.cls("column-range"))]", in: row))
            let feedback = page.text(page.first("./td[\(HTML.cls("column-feedback"))]", in: row))
            return MoodleGradeLine(index: index, name: name, grade: grade.isEmpty ? "-" : grade,
                                   range: range.isEmpty ? nil : range, feedback: feedback.isEmpty ? nil : feedback)
        }
    }

    // MARK: Téléchargement

    struct DownloadedFile: Sendable {
        /// Fichier temporaire portant déjà son vrai nom.
        let fileURL: URL
        let name: String
        let byteSize: Int
    }

    /// Télécharge une ressource (lien d'activité « resource » ou lien pluginfile.php).
    func download(_ link: URL) async throws -> DownloadedFile {
        var file = try await rawDownload(Self.readable(link))

        // Certaines ressources s'affichent dans une page intermédiaire qui contient le vrai lien.
        if file.mimeType.contains("html") && !file.url.path.contains("/pluginfile.php") {
            let data = try Data(contentsOf: file.fileURL)
            try? FileManager.default.removeItem(at: file.fileURL)
            let page = try MoodlePage(url: file.url, data: data)
            let target = page.first(
                ".//a[contains(@href, '/pluginfile.php')]/@href | .//iframe[contains(@src, '/pluginfile.php')]/@src | .//object[contains(@data, '/pluginfile.php')]/@data",
                in: page.main ?? page.document
            )?.stringValue
            let isContainer = file.url.path.contains(#/\/mod\/(folder|assign|forum)\//#)
            guard let target, !isContainer, let next = URL(string: target, relativeTo: file.url)?.absoluteURL else {
                throw MoodleError.refused("Cette page n'est pas un fichier : ouvre-la dans Moodle pour choisir le document.")
            }
            file = try await rawDownload(Self.readable(next))
        }

        guard file.byteSize <= Self.maxDownloadBytes else {
            try? FileManager.default.removeItem(at: file.fileURL)
            throw MoodleError.refused("Fichier trop volumineux (plus de 500 Mo).")
        }
        let name = Self.safeFileName(file.url.lastPathComponent.removingPercentEncoding ?? file.url.lastPathComponent)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("moodle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let named = folder.appendingPathComponent(name)
        try FileManager.default.moveItem(at: file.fileURL, to: named)
        return DownloadedFile(fileURL: named, name: name, byteSize: file.byteSize)
    }

    private func rawDownload(_ url: URL) async throws -> MoodleDownload {
        try await withSession {
            let file = try await http.download(url)
            if file.url.path.hasPrefix("/login/") || file.url.host == MoodleEndpoint.casHost {
                try? FileManager.default.removeItem(at: file.fileURL)
                return .expired
            }
            guard (200..<300).contains(file.status) else {
                try? FileManager.default.removeItem(at: file.fileURL)
                throw MoodleError.http(file.status, nil)
            }
            return .done(file)
        }
    }

    // MARK: Garde-fous (portage de `src/guards.ts`)

    static func moodleURL(_ path: String) -> URL {
        URL(string: path, relativeTo: MoodleEndpoint.origin)?.absoluteURL ?? MoodleEndpoint.origin
    }

    /// La lecture ne doit rien modifier : les liens d'action (`sesskey`) et les tentatives de test sont refusés.
    static func readable(_ url: URL) throws -> URL {
        guard url.scheme == "https", url.host == MoodleEndpoint.moodleHost else {
            throw MoodleError.refused("Seules les adresses https://\(MoodleEndpoint.moodleHost) sont acceptées.")
        }
        let path = (url.path.removingPercentEncoding ?? url.path).replacingOccurrences(of: #"/{2,}"#, with: "/", options: .regularExpression)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems ?? []
        if query.contains(where: { $0.name == "sesskey" }) {
            throw MoodleError.refused("Lien refusé : il déclenche une action.")
        }
        if path.hasPrefix("/login/") { throw MoodleError.refused("Lien refusé : page de connexion.") }
        if path.contains(#/^\/mod\/quiz\/(startattempt|attempt|processattempt|summary)\.php/#) {
            throw MoodleError.refused("Lien refusé : les tentatives de test se font dans le navigateur.")
        }
        return url
    }

    /// Nom de fichier sûr, sans chemin ni caractère réservé.
    static func safeFileName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "<>:\"/\\|?*").union(.controlCharacters)
        var clean = String(String.UnicodeScalarView(name.unicodeScalars.map { forbidden.contains($0) ? "_" : $0 }))
        while clean.hasPrefix(".") { clean.removeFirst() }
        while clean.hasSuffix(".") || clean.hasSuffix(" ") { clean.removeLast() }
        clean = String(clean.suffix(150)).trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "fichier" : clean
    }

    /// `Promise.all` avec un nombre limité de requêtes simultanées, pour ménager le serveur.
    static func mapLimit<T: Sendable, R: Sendable>(_ items: [T], limit: Int,
                                                   _ run: @escaping @Sendable (T) async -> R) async -> [R] {
        await withTaskGroup(of: (Int, R).self) { group in
            var results = [R?](repeating: nil, count: items.count)
            var next = 0
            for _ in 0..<min(limit, items.count) {
                let index = next
                group.addTask { (index, await run(items[index])) }
                next += 1
            }
            while let (index, value) = await group.next() {
                results[index] = value
                if next < items.count {
                    let index = next
                    group.addTask { (index, await run(items[index])) }
                    next += 1
                }
            }
            return results.compactMap { $0 }
        }
    }
}
