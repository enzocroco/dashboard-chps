import Foundation

/// Calculs purs dérivés des modèles (sans état UI).
extension Course {
    var openTodos: [TodoItem] { todos.filter { !$0.isDone } }

    var todoProgress: Double {
        guard !todos.isEmpty else { return 0 }
        return Double(todos.count - openTodos.count) / Double(todos.count)
    }

    var upcomingAssignments: [Assignment] {
        assignments
            .filter { !$0.isSubmitted && $0.dueDate >= .now }
            .sorted { $0.dueDate < $1.dueDate }
    }

    var nextAssignment: Assignment? { upcomingAssignments.first }

    var sortedAssessments: [Assessment] {
        let order = AssessmentKind.allCases
        return assessments.sorted {
            (order.firstIndex(of: $0.kind) ?? 0) < (order.firstIndex(of: $1.kind) ?? 0)
        }
    }

    /// Moyenne provisoire sur les évaluations notées, repondérée. `nil` si aucune note.
    var provisionalAverage: Double? {
        let graded = assessments.filter { $0.grade != nil && $0.weight > 0 }
        let totalWeight = graded.reduce(0) { $0 + $1.weight }
        guard totalWeight > 0 else { return nil }
        return graded.reduce(0) { $0 + ($1.grade ?? 0) * $1.weight } / totalWeight
    }
}

extension Assignment {
    /// Échéance dans moins de 48 h.
    var isUrgent: Bool {
        let remaining = dueDate.timeIntervalSinceNow
        return remaining >= 0 && remaining < 48 * 3600
    }
}

extension TodoItem {
    var isOverdue: Bool {
        guard let dueDate, !isDone else { return false }
        return dueDate < DS.calendar.startOfDay(for: .now)
    }
}

enum DateText {
    static func dayMonth(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(DS.locale))
    }

    static func dayMonthTime(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)
            .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(DS.locale))
    }

    /// « Aujourd'hui », « Demain », sinon « jeu. 11 déc. ».
    static func relativeDay(_ date: Date) -> String {
        let calendar = DS.calendar
        if calendar.isDateInToday(date) { return "Aujourd'hui" }
        if calendar.isDateInTomorrow(date) { return "Demain" }
        if calendar.isDateInYesterday(date) { return "Hier" }
        return dayMonth(date)
    }
}

/// Mise en forme d'une note sur 20 (virgule décimale française).
enum GradeText {
    static func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(DS.locale))
    }
}
