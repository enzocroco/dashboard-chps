import Foundation

/// Lecture de `mesinfos/notes.php` (THoR, Bootstrap 5).
///
/// Structure : un onglet par semestre (`#tab_N` → `#contenu_N`), puis une table où chaque UE commence par
/// un `<thead>` contenant le lien `fiche.php?EC=CODE`, la ligne des sessions, une ligne par épreuve
/// (note et pourcentage pour chaque session) et une ligne « Total ».
enum ThorParser {
    static func semesters(html: String) -> [ThorSemester] {
        let names = MailParser.matches(#"id="tab_(\d+)"[^>]*>([\s\S]*?)</a>"#, in: html)
            .map { (index: $0[0], name: MailText.plain($0[1])) }
        guard !names.isEmpty else {
            let units = self.units(in: html)
            return units.isEmpty ? [] : [ThorSemester(name: "Notes", units: units)]
        }
        return names.compactMap { tab in
            guard let start = html.range(of: "id=\"contenu_\(tab.index)\"") else { return nil }
            let rest = html[start.upperBound...]
            let end = rest.range(of: "id=\"contenu_")?.lowerBound ?? rest.endIndex
            let pane = String(rest[..<end])
            let semesterTotal = MailParser.firstMatch(#"<th[^>]*>\s*Total semestre[\s\S]*?</th>\s*(<td[\s\S]*?</td>)"#, in: pane)
            return ThorSemester(name: tab.name, units: units(in: pane), total: semesterTotal.map(total))
        }
    }

    static func units(in pane: String) -> [ThorUnit] {
        let blocks = pane.components(separatedBy: "<thead>").dropFirst()
        var units: [ThorUnit] = []
        var header: (code: String, title: String, ects: Int?, points: Int?)?
        var rows: [String] = []

        func flush() {
            guard let header else { return }
            units.append(unit(header: header, rows: rows))
        }

        for block in blocks {
            if let link = MailParser.firstMatch(#"(<a[^>]*fiche\.php\?EC=[\s\S]*?</a>)"#, in: block) {
                flush()
                let label = MailText.plain(link)
                let parts = label.components(separatedBy: " - ")
                let code = MailParser.firstMatch(#"EC=([A-Za-z0-9_-]+)"#, in: link) ?? parts.first ?? label
                let title = parts.count > 1 ? parts.dropFirst().joined(separator: " - ") : label
                let cells = MailParser.matches(#"<td[^>]*>([\s\S]*?)</td>"#, in: block).map { MailText.plain($0[0]) }
                header = (code, title,
                          cells.first { $0.contains("ECTS") }.flatMap(Self.integer),
                          cells.first { $0.contains("pts") }.flatMap(Self.integer))
                rows = []
            }
            rows += MailParser.matches(#"(<tr[^>]*>[\s\S]*?</tr>)"#, in: block).map { $0[0] }
        }
        flush()
        return units
    }

    private static func unit(header: (code: String, title: String, ects: Int?, points: Int?), rows: [String]) -> ThorUnit {
        var sessions: [String] = []
        var exams: [ThorExam] = []
        var totals: [ThorTotal] = []
        for row in rows {
            guard let label = MailParser.firstMatch(#"<th[^>]*>([\s\S]*?)</th>"#, in: row).map(MailText.plain) else { continue }
            if row.contains("fiche.php?EC=") { continue }
            if label.lowercased().hasPrefix("epreuve") || label.lowercased().hasPrefix("épreuve") {
                sessions = MailParser.matches(#"<th[^>]*>([\s\S]*?)</th>"#, in: row).dropFirst().map { MailText.plain($0[0]) }
                continue
            }
            let cells = MailParser.matches(#"<td[^>]*>([\s\S]*?)</td>"#, in: row).map { $0[0] }
            if label.lowercased() == "total" {
                totals = cells.map(total)
                continue
            }
            if label.lowercased().hasPrefix("total") { continue }
            var results: [ThorResult?] = []
            var index = 0
            while index < cells.count {
                let gradeText = MailText.plain(cells[index])
                let weightText = index + 1 < cells.count ? MailText.plain(cells[index + 1]) : ""
                if gradeText.isEmpty && weightText.isEmpty {
                    results.append(nil)
                } else {
                    results.append(ThorResult(grade: grade(gradeText), text: gradeText,
                                              weight: number(weightText.replacingOccurrences(of: "%", with: ""))))
                }
                index += 2
            }
            exams.append(ThorExam(name: label, results: results))
        }
        return ThorUnit(code: header.code, title: header.title, ects: header.ects, points: header.points,
                        sessions: sessions.isEmpty ? ["Session 1", "Session 2"] : sessions, exams: exams, totals: totals)
    }

    private static func total(_ cell: String) -> ThorTotal {
        let lines = cell.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .components(separatedBy: "\n").map(MailText.plain).filter { !$0.isEmpty }
        let main = lines.first ?? ""
        let pairs = MailParser.matches(#"(\d+(?:[.,]\d+)?)\s*/\s*(\d+)"#, in: main)
            .compactMap { pair -> (value: Double, max: Double)? in
                guard let value = number(pair[0]), let max = number(pair[1]) else { return nil }
                return (value, max)
            }
        let onTwenty = pairs.last { $0.max == 20 }
        let points = pairs.first { $0.max != 20 } ?? (pairs.count > 1 ? pairs.first : nil)
        return ThorTotal(text: main, points: points?.value, maxPoints: points?.max, grade: onTwenty?.value,
                         note: lines.count > 1 ? lines.dropFirst().joined(separator: " ") : nil)
    }

    /// « 14,5 », « 14.50 », « 14,5/20 » → 14.5 ; « - », « ABI », vide → nil.
    static func grade(_ text: String) -> Double? {
        let head = text.components(separatedBy: "/").first ?? text
        guard let value = number(head), (0...20).contains(value) else { return nil }
        return value
    }

    static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    private static func integer(_ text: String) -> Int? {
        MailParser.firstMatch(#"(\d+)"#, in: text).flatMap { Int($0) }
    }
}
