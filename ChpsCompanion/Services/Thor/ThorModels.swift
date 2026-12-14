import Foundation

/// THoR (thor.univ-reims.fr) : notes provisoires de l'UFR SEN, accessibles uniquement depuis le réseau URCA (eduVPN).
enum ThorEndpoint {
    static let host = "thor.univ-reims.fr"
    static let base = URL(string: "https://thor.univ-reims.fr/")!
    static let login = URL(string: "https://thor.univ-reims.fr/login.php")!
    static let grades = URL(string: "https://thor.univ-reims.fr/mesinfos/notes.php")!
    static let allowedHosts: Set<String> = [host, MoodleEndpoint.casHost]
}

/// Notes lues sur THoR, conservées sur le Mac (consultables sans VPN).
struct ThorSnapshot: Codable, Sendable, Equatable {
    var fetchedAt: Date
    var semesters: [ThorSemester]

    var allUnits: [ThorUnit] { semesters.flatMap(\.units) }
    var gradeCount: Int { allUnits.reduce(0) { $0 + $1.gradedCount } }
}

struct ThorSemester: Codable, Sendable, Equatable, Identifiable {
    /// « Semestre 7 (CHPS S7) ».
    let name: String
    let units: [ThorUnit]
    /// « Total semestre » (points et moyenne sur 20).
    var total: ThorTotal?

    var id: String { name }

    var semesterCode: SemesterCode? {
        SemesterCode.allCases.sorted { $0.rawValue.count > $1.rawValue.count }
            .first { name.range(of: "\\b\($0.rawValue)\\b", options: .regularExpression) != nil }
    }
}

struct ThorUnit: Codable, Sendable, Equatable, Identifiable {
    /// Code THoR (ex. « CHPS0701 »).
    let code: String
    let title: String
    let ects: Int?
    let points: Int?
    /// Intitulés des colonnes (« Session 1 », « Session 2 »).
    let sessions: [String]
    let exams: [ThorExam]
    /// Total par session (fourchette tant que toutes les notes ne sont pas saisies).
    let totals: [ThorTotal]

    var id: String { code }
    var gradedCount: Int { exams.reduce(0) { $0 + $1.results.compactMap { $0?.grade }.count } }

    /// Moyenne provisoire de la session 1 sur les épreuves notées (repondérée).
    var provisionalAverage: Double? {
        let graded = exams.compactMap { $0.results.first ?? nil }.filter { $0.grade != nil && ($0.weight ?? 0) > 0 }
        let weight = graded.reduce(0) { $0 + ($1.weight ?? 0) }
        guard weight > 0 else { return nil }
        return graded.reduce(0) { $0 + ($1.grade ?? 0) * ($1.weight ?? 0) } / weight
    }

    /// Correspondance avec une UE de l'app : mêmes chiffres de code (« CHPS0701 » ↔ « CHPS-701 »), sinon même intitulé.
    func matches(_ course: Course) -> Bool {
        let digits = { (text: String) in String(text.filter(\.isNumber).drop { $0 == "0" }) }
        let lhs = digits(code)
        if !lhs.isEmpty, lhs == digits(course.code) { return true }
        let normalize = { (text: String) in
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: DS.locale)
                .filter { $0.isLetter || $0.isNumber }
        }
        return !course.title.isEmpty && normalize(title) == normalize(course.title)
    }
}

struct ThorExam: Codable, Sendable, Equatable, Identifiable {
    let name: String
    /// Un résultat par session ; `nil` si l'épreuve n'existe pas dans cette session.
    let results: [ThorResult?]

    var id: String { name }
}

struct ThorResult: Codable, Sendable, Equatable {
    /// Note sur 20, `nil` tant qu'elle n'est pas saisie (« - »).
    let grade: Double?
    let text: String
    /// Pondération en pourcentage.
    let weight: Double?
}

/// Total d'une UE (« 12/30 - 8/20 ») ou du semestre (« 120/300 (8/20) »).
struct ThorTotal: Codable, Sendable, Equatable {
    let text: String
    let points: Double?
    let maxPoints: Double?
    /// Moyenne sur 20.
    let grade: Double?
    /// Remarque (« Pas toutes les notes ») : moyenne encore partielle.
    let note: String?

    var isComplete: Bool { note == nil && grade != nil }
}

/// Nouvelle note apparue entre deux relevés.
struct ThorNewGrade: Sendable, Equatable {
    let unitCode: String
    let unitTitle: String
    let exam: String
    let grade: Double
}

extension ThorSnapshot {
    /// Notes présentes ici mais absentes (ou différentes) dans `old`.
    func newGrades(since old: ThorSnapshot?) -> [ThorNewGrade] {
        guard let old else { return [] }
        var known: [String: Double] = [:]
        for unit in old.allUnits {
            for exam in unit.exams {
                for (index, result) in exam.results.enumerated() {
                    if let grade = result?.grade { known["\(unit.code)|\(exam.name)|\(index)"] = grade }
                }
            }
        }
        var fresh: [ThorNewGrade] = []
        for unit in allUnits {
            for exam in unit.exams {
                for (index, result) in exam.results.enumerated() {
                    guard let grade = result?.grade, known["\(unit.code)|\(exam.name)|\(index)"] != grade else { continue }
                    fresh.append(ThorNewGrade(unitCode: unit.code, unitTitle: unit.title,
                                              exam: index == 0 ? exam.name : "\(exam.name) (session \(index + 1))", grade: grade))
                }
            }
        }
        return fresh
    }
}
