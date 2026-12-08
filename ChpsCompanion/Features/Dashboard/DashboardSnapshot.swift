import Foundation

/// Agrégats du tableau de bord, calculés à partir des modèles (fonction pure de `now`).
struct DashboardSnapshot {
    let semesterCourses: [Course]
    let nextAssignment: Assignment?
    let assignmentsWithin7Days: Int
    let openTodos: Int
    let weekDone: Int
    let weekTotal: Int
    let todayTodos: [TodoItem]
    let workload: [[WorkloadMatrix.Day]]
    let semesterECTS: Int
    let provisionalAverage: Double?
    /// Prochain cours (événement importé rattaché à une UE du semestre, sinon premier événement à venir).
    let nextClass: CachedEvent?

    init(courses: [Course], assignments: [Assignment], todos: [TodoItem], events: [CachedEvent] = [],
         semester: SemesterCode, now: Date = .now) {
        let calendar = DS.calendar
        let startOfToday = calendar.startOfDay(for: now)
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now

        let semesterCourses = courses.filter { $0.semester == semester }
        self.semesterCourses = semesterCourses
        let codes = Set(semesterCourses.map(\.code))

        let semesterAssignments = assignments.filter { !$0.isSubmitted && codes.contains($0.course?.code ?? "") }
        let semesterTodos = todos.filter { codes.contains($0.course?.code ?? "") }

        let upcoming = semesterAssignments.filter { $0.dueDate >= now }.sorted { $0.dueDate < $1.dueDate }
        nextAssignment = upcoming.first
        let in7Days = calendar.date(byAdding: .day, value: 7, to: now) ?? now
        assignmentsWithin7Days = upcoming.filter { $0.dueDate <= in7Days }.count

        openTodos = semesterTodos.filter { !$0.isDone }.count

        let week = calendar.dateInterval(of: .weekOfYear, for: now)
        let weekTodos = semesterTodos.filter { item in
            guard let due = item.dueDate, let week else { return false }
            return week.contains(due)
        }
        weekTotal = weekTodos.count
        weekDone = weekTodos.filter(\.isDone).count

        todayTodos = semesterTodos
            .filter { item in
                guard !item.isDone, let due = item.dueDate else { return false }
                return due < endOfToday
            }
            .sorted { ($0.dueDate ?? .distantPast) < ($1.dueDate ?? .distantPast) }

        // Matrice : 4 semaines à partir du lundi courant.
        let weekStart = week?.start ?? startOfToday
        var loadByDay: [Date: Int] = [:]
        for item in semesterTodos where !item.isDone {
            if let due = item.dueDate { loadByDay[calendar.startOfDay(for: due), default: 0] += 1 }
        }
        for item in semesterAssignments {
            loadByDay[calendar.startOfDay(for: item.dueDate), default: 0] += 1
        }
        workload = (0..<4).map { weekIndex in
            (0..<7).map { dayIndex in
                let date = calendar.date(byAdding: .day, value: weekIndex * 7 + dayIndex, to: weekStart) ?? weekStart
                return WorkloadMatrix.Day(date: date,
                                          load: loadByDay[date] ?? 0,
                                          isToday: calendar.isDate(date, inSameDayAs: now),
                                          isPast: date < startOfToday)
            }
        }

        let upcomingEvents = events.filter { !$0.isAllDay && $0.end > now }.sorted { $0.start < $1.start }
        nextClass = upcomingEvents.first { codes.contains($0.courseCode ?? "") } ?? upcomingEvents.first

        semesterECTS = semesterCourses.reduce(0) { $0 + $1.ects }

        // Moyenne pondérée par les ECTS des UE déjà notées.
        let graded = semesterCourses.compactMap { course in course.provisionalAverage.map { (course.ects, $0) } }
        let gradedECTS = graded.reduce(0) { $0 + $1.0 }
        provisionalAverage = gradedECTS > 0
            ? graded.reduce(0) { $0 + Double($1.0) * $1.1 } / Double(gradedECTS)
            : nil
    }
}
