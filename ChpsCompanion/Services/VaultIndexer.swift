import Foundation

/// Résumé d'une note du Vault (le fichier `.md` reste la source de vérité).
struct VaultNote: Identifiable, Hashable, Sendable {
    /// Chemin relatif à la racine du Vault, ex. `CHPS/CHPS-701/MPI.md`.
    let path: String
    let title: String
    let tags: [String]
    let links: [String]
    let modified: Date
    let excerpt: String

    var id: String { path }
    var folder: String { (path as NSString).deletingLastPathComponent }
    var baseName: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
}

/// Analyse légère du Markdown Obsidian : front matter, titre, #tags, [[wikilinks]].
enum MarkdownParser {
    static func summary(of text: String, path: String, modified: Date) -> VaultNote {
        let (frontMatter, body) = splitFrontMatter(text)
        let baseName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension

        var title = frontMatter["title"].map(unquote) ?? ""
        if title.isEmpty, let heading = body.split(separator: "\n").first(where: { $0.hasPrefix("# ") }) {
            title = String(heading.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        if title.isEmpty { title = baseName }

        var tags = Set(frontMatterList(frontMatter["tags"]).map { $0.lowercased() })
        tags.formUnion(inlineTags(in: body))

        let excerpt = body
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("```") && !$0.hasPrefix("$$") && !$0.hasPrefix("---") }
            .map { String($0.prefix(140)) } ?? ""

        return VaultNote(path: path, title: title, tags: tags.sorted(), links: wikilinks(in: body),
                         modified: modified, excerpt: excerpt)
    }

    /// Sépare le front matter YAML (`---` … `---`) du corps. Seules les clés simples et listes sont lues.
    static func splitFrontMatter(_ text: String) -> ([String: String], String) {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n") else { return ([:], normalized) }
        let rest = normalized.dropFirst(4)
        guard let end = rest.range(of: "\n---") else { return ([:], normalized) }
        var values: [String: String] = [:]
        var currentKey: String?
        for line in rest[..<end.lowerBound].split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- "), let key = currentKey {
                values[key, default: ""] += (values[key]?.isEmpty == false ? "," : "") + trimmed.dropFirst(2)
            } else if let colon = line.firstIndex(of: ":"), !line.hasPrefix(" ") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                values[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                currentKey = key
            }
        }
        let bodyStart = rest[end.upperBound...].drop { $0 != "\n" }.dropFirst()
        return (values, String(bodyStart))
    }

    static func frontMatterList(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
            .split(separator: ",")
            .map { unquote(String($0)).trimmingCharacters(in: CharacterSet(charactersIn: "# ")) }
            .filter { !$0.isEmpty }
    }

    /// `#chps/chps-701`, `#mpi` (hors blocs de code, hors titres Markdown).
    static func inlineTags(in body: String) -> Set<String> {
        var tags = Set<String>()
        var inCode = false
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inCode.toggle(); continue }
            if inCode { continue }
            for match in line.matches(of: #/(?:^|\s)#([\p{L}\p{N}_\-\/]+)/#) {
                let tag = String(match.1)
                if tag.contains(where: \.isLetter) { tags.insert(tag.lowercased()) }
            }
        }
        return tags
    }

    /// Cibles des `[[note]]`, `[[note|alias]]`, `[[note#section]]`.
    static func wikilinks(in body: String) -> [String] {
        body.matches(of: #/\[\[([^\]\|#]+)(?:#[^\]\|]*)?(?:\|[^\]]*)?\]\]/#).map {
            String($0.1).trimmingCharacters(in: .whitespaces)
        }
    }

    private static func unquote(_ value: String) -> String {
        value.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
    }
}

/// Indexation du Vault hors du thread principal, avec cache par date de modification.
actor VaultIndexer {
    struct Snapshot: Sendable {
        let notes: [VaultNote]
        let folders: [String]
    }

    private var cache: [String: VaultNote] = [:]

    func index(root: URL) -> Snapshot {
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return Snapshot(notes: [], folders: [])
        }
        let rootPath = root.standardizedFileURL.path
        var notes: [VaultNote] = []
        var folders: [String] = []
        var seen = Set<String>()

        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let relative = Self.relativePath(of: url, rootPath: rootPath)
            if values?.isDirectory == true {
                folders.append(relative)
                continue
            }
            guard url.pathExtension.lowercased() == "md" else { continue }
            let modified = values?.contentModificationDate ?? .distantPast
            seen.insert(relative)
            if let cached = cache[relative], cached.modified == modified {
                notes.append(cached)
                continue
            }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let note = MarkdownParser.summary(of: text, path: relative, modified: modified)
            cache[relative] = note
            notes.append(note)
        }
        cache = cache.filter { seen.contains($0.key) }
        return Snapshot(notes: notes.sorted { $0.modified > $1.modified },
                        folders: folders.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    func reset() { cache = [:] }

    static func relativePath(of url: URL, rootPath: String) -> String {
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath) else { return url.lastPathComponent }
        return String(path.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}
