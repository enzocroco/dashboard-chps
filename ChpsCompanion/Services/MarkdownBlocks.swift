import Foundation

/// Bloc Markdown (sous-ensemble Obsidian utile en cours).
enum MarkdownBlock: Identifiable {
    case heading(level: Int, text: String, line: Int)
    case paragraph(text: String, line: Int)
    case listItem(indent: Int, checked: Bool?, text: String, line: Int)
    case code(language: String, text: String, line: Int)
    case math(text: String, line: Int)
    case quote(text: String, line: Int)
    case rule(line: Int)

    var id: Int {
        switch self {
        case .heading(_, _, let line), .paragraph(_, let line), .listItem(_, _, _, let line),
             .code(_, _, let line), .math(_, let line), .quote(_, let line), .rule(let line):
            line
        }
    }

    /// Découpe le corps (sans front matter) en blocs ; `line` = index de la première ligne dans le texte complet.
    static func parse(_ text: String) -> [MarkdownBlock] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var index = 0

        // Front matter ignoré à l'affichage.
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
            index = end + 1
        }

        var paragraph: [String] = []
        var paragraphStart = 0
        func flushParagraph() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(text: paragraph.joined(separator: "\n"), line: paragraphStart))
                paragraph = []
            }
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                let start = index
                var body: [String] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    body.append(lines[index])
                    index += 1
                }
                blocks.append(.code(language: language, text: body.joined(separator: "\n"), line: start))
                index += 1
                continue
            }
            if trimmed.hasPrefix("$$") {
                flushParagraph()
                let start = index
                var body: [String] = []
                let inline = trimmed.dropFirst(2)
                if inline.hasSuffix("$$"), inline.count >= 2 {
                    blocks.append(.math(text: String(inline.dropLast(2)), line: start))
                    index += 1
                    continue
                }
                if !inline.isEmpty { body.append(String(inline)) }
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("$$") {
                    body.append(lines[index])
                    index += 1
                }
                blocks.append(.math(text: body.joined(separator: "\n"), line: start))
                index += 1
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
            } else if let level = headingLevel(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: level, text: String(trimmed.dropFirst(level + 1)), line: index))
            } else if trimmed == "---" || trimmed == "***" {
                flushParagraph()
                blocks.append(.rule(line: index))
            } else if trimmed.hasPrefix("> ") {
                flushParagraph()
                blocks.append(.quote(text: String(trimmed.dropFirst(2)), line: index))
            } else if let item = listItem(line) {
                flushParagraph()
                blocks.append(.listItem(indent: item.indent, checked: item.checked, text: item.text, line: index))
            } else {
                if paragraph.isEmpty { paragraphStart = index }
                paragraph.append(trimmed)
            }
            index += 1
        }
        flushParagraph()
        return blocks
    }

    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    private static func listItem(_ line: String) -> (indent: Int, checked: Bool?, text: String)? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.count / 2
        var rest = line.trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") || rest.hasPrefix("+ ") {
            rest = String(rest.dropFirst(2))
        } else if let dot = rest.firstIndex(of: "."), rest[..<dot].allSatisfy(\.isNumber), !rest[..<dot].isEmpty,
                  rest[rest.index(after: dot)...].hasPrefix(" ") {
            rest = String(rest[rest.index(dot, offsetBy: 2)...])
        } else {
            return nil
        }
        if rest.hasPrefix("[ ] ") { return (indent, false, String(rest.dropFirst(4))) }
        if rest.lowercased().hasPrefix("[x] ") { return (indent, true, String(rest.dropFirst(4))) }
        return (indent, nil, rest)
    }

    /// Bascule `- [ ]` ↔ `- [x]` à la ligne donnée.
    static func toggleCheckbox(in text: String, line: Int) -> String {
        var lines = text.components(separatedBy: "\n")
        guard lines.indices.contains(line) else { return text }
        if let range = lines[line].range(of: "[ ]") {
            lines[line].replaceSubrange(range, with: "[x]")
        } else if let range = lines[line].range(of: "[x]") ?? lines[line].range(of: "[X]") {
            lines[line].replaceSubrange(range, with: "[ ]")
        }
        return lines.joined(separator: "\n")
    }
}
