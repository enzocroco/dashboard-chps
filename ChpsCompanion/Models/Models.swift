import Foundation
import SwiftData

// MARK: - Énumérations (stockées en String pour rester filtrables dans les #Predicate)

enum SemesterCode: String, CaseIterable, Identifiable, Codable, Sendable {
    case s7 = "S7", s8 = "S8", s9 = "S9", s10 = "S10"

    var id: String { rawValue }
    var level: String { self == .s7 || self == .s8 ? "M1" : "M2" }
    /// Crédits attendus pour valider un semestre.
    static let expectedECTS = 30
}

enum CourseTint: String, CaseIterable, Identifiable, Codable, Sendable {
    case sage, slate, sand, brick, plum, teal
    var id: String { rawValue }

    var name: String {
        switch self {
        case .sage: "Sauge"
        case .slate: "Ardoise"
        case .sand: "Sable"
        case .brick: "Brique"
        case .plum: "Prune"
        case .teal: "Pétrole"
        }
    }
}

enum AssessmentKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case cc = "CC", tp = "TP", ct = "CT"
    var id: String { rawValue }

    var name: String {
        switch self {
        case .cc: "Contrôle continu"
        case .tp: "Travaux pratiques"
        case .ct: "Contrôle terminal"
        }
    }
}

enum AssignmentKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case tp = "TP", project = "Projet", exam = "Examen", submission = "Rendu", defense = "Soutenance"
    var id: String { rawValue }
}

enum AssignmentPriority: Int, CaseIterable, Identifiable, Codable, Sendable {
    case low = 0, normal = 1, high = 2
    var id: Int { rawValue }

    var name: String {
        switch self {
        case .low: "Basse"
        case .normal: "Normale"
        case .high: "Haute"
        }
    }
}

enum CalendarSyncState: String, Codable, Sendable {
    case localOnly, pending, synced, failed
}

// MARK: - Unité d'enseignement

@Model
final class Course {
    @Attribute(.unique) var code: String
    var title: String
    var teachers: [String]
    var rooms: [String]
    var ects: Int
    var semesterRaw: String
    var tintRaw: String
    var createdAt: Date
    /// Mots-clés pour rattacher les cours de l'emploi du temps (ADE / Google) à cette UE.
    var calendarKeywords: [String] = []
    /// Dossier du Vault Obsidian associé (chemin relatif à la racine du Vault).
    var vaultFolder: String?
    /// Note index de l'UE dans le Vault (chemin relatif).
    var vaultIndexNote: String?
    /// Cours Moodle (cours.univ-reims.fr) rattaché à cette UE.
    var moodleCourseID: Int?

    @Relationship(deleteRule: .cascade, inverse: \Assessment.course)
    var assessments: [Assessment] = []

    @Relationship(deleteRule: .cascade, inverse: \TodoItem.course)
    var todos: [TodoItem] = []

    @Relationship(deleteRule: .cascade, inverse: \Assignment.course)
    var assignments: [Assignment] = []

    @Relationship(deleteRule: .cascade, inverse: \ImportedFile.course)
    var files: [ImportedFile] = []

    init(code: String,
         title: String,
         teachers: [String] = [],
         rooms: [String] = [],
         ects: Int,
         semester: SemesterCode,
         tint: CourseTint,
         createdAt: Date = .now) {
        self.code = code
        self.title = title
        self.teachers = teachers
        self.rooms = rooms
        self.ects = ects
        self.semesterRaw = semester.rawValue
        self.tintRaw = tint.rawValue
        self.createdAt = createdAt
    }

    var semester: SemesterCode {
        get { SemesterCode(rawValue: semesterRaw) ?? .s7 }
        set { semesterRaw = newValue.rawValue }
    }

    var tint: CourseTint {
        get { CourseTint(rawValue: tintRaw) ?? .slate }
        set { tintRaw = newValue.rawValue }
    }
}

// MARK: - Modalité d'évaluation (CC / TP / CT)

@Model
final class Assessment {
    var kindRaw: String
    /// Pondération entre 0 et 1.
    var weight: Double
    /// Note sur 20, si connue.
    var grade: Double?
    var course: Course?

    init(kind: AssessmentKind, weight: Double, grade: Double? = nil) {
        self.kindRaw = kind.rawValue
        self.weight = weight
        self.grade = grade
    }

    var kind: AssessmentKind { AssessmentKind(rawValue: kindRaw) ?? .cc }
}

// MARK: - Tâche par matière

@Model
final class TodoItem {
    var title: String
    var isDone: Bool
    var createdAt: Date
    var completedAt: Date?
    /// `nil` = tâche non planifiée.
    var dueDate: Date?
    var course: Course?

    init(title: String, dueDate: Date? = nil, isDone: Bool = false, createdAt: Date = .now) {
        self.title = title
        self.dueDate = dueDate
        self.isDone = isDone
        self.createdAt = createdAt
        self.completedAt = isDone ? createdAt : nil
    }
}

// MARK: - Devoir (synchronisé avec Google Calendar en Phase 2)

@Model
final class Assignment {
    var title: String
    var kindRaw: String
    var dueDate: Date
    var priorityRaw: Int
    var submitURL: String?
    var instructions: String
    var isSubmitted: Bool
    var googleEventID: String?
    var syncStateRaw: String
    var createdAt: Date
    var course: Course?
    /// Envoyer ce devoir vers Google Calendar.
    var syncToCalendar: Bool = false
    /// Rappel avant l'échéance, en minutes (0 = aucun).
    var reminderMinutes: Int = 1440
    /// Calendrier Google qui contient l'événement actuel.
    var googleCalendarID: String?
    var lastSyncError: String?
    var updatedAt: Date = Date.now
    /// Échéance Moodle d'origine (`moodle:<lien de l'activité>`), si le devoir a été importé.
    var moodleKey: String?
    /// Dernière date d'échéance lue dans Moodle (une date modifiée à la main n'est écrasée que si Moodle change la sienne).
    var moodleDueDate: Date?

    init(title: String,
         kind: AssignmentKind,
         dueDate: Date,
         priority: AssignmentPriority = .normal,
         submitURL: String? = nil,
         instructions: String = "",
         syncToCalendar: Bool = false,
         reminderMinutes: Int = 1440,
         createdAt: Date = .now) {
        self.title = title
        self.kindRaw = kind.rawValue
        self.dueDate = dueDate
        self.priorityRaw = priority.rawValue
        self.submitURL = submitURL
        self.instructions = instructions
        self.isSubmitted = false
        self.googleEventID = nil
        self.syncToCalendar = syncToCalendar
        self.reminderMinutes = reminderMinutes
        self.syncStateRaw = (syncToCalendar ? CalendarSyncState.pending : .localOnly).rawValue
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }

    var kind: AssignmentKind {
        get { AssignmentKind(rawValue: kindRaw) ?? .submission }
        set { kindRaw = newValue.rawValue }
    }

    var priority: AssignmentPriority {
        get { AssignmentPriority(rawValue: priorityRaw) ?? .normal }
        set { priorityRaw = newValue.rawValue }
    }

    var syncState: CalendarSyncState {
        get { CalendarSyncState(rawValue: syncStateRaw) ?? .localOnly }
        set { syncStateRaw = newValue.rawValue }
    }
}

// MARK: - Événement importé (Google Calendar ou emploi du temps ADE .ics)

@Model
final class CachedEvent {
    /// `ics:<UID>` ou `g:<calendarID>:<eventID>`.
    @Attribute(.unique) var uid: String
    /// `ics` ou `google:<calendarID>`.
    var source: String
    var calendarName: String
    var title: String
    var location: String
    var notes: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    /// UE rattachée automatiquement (code), si reconnue.
    var courseCode: String?

    init(uid: String, source: String, calendarName: String, title: String, location: String, notes: String,
         start: Date, end: Date, isAllDay: Bool, courseCode: String?) {
        self.uid = uid
        self.source = source
        self.calendarName = calendarName
        self.title = title
        self.location = location
        self.notes = notes
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.courseCode = courseCode
    }
}

// MARK: - Fichier importé (PDF, image) rattaché à une UE

enum FileStorage: String, Codable, Sendable {
    /// Dans le dossier d'attachements du Vault Obsidian.
    case vault
    /// Dans le conteneur de l'app (pas de Vault configuré).
    case local
}

enum FileKind: String, Codable, Sendable {
    case pdf, image, other
}

enum FileCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case lecture = "Cours", lab = "Sujet TP", paper = "Article", figure = "Schéma", other = "Autre"
    var id: String { rawValue }

    /// Devine la catégorie depuis le nom du fichier.
    static func guess(fileName: String, kind: FileKind) -> FileCategory {
        let name = fileName.lowercased()
        if kind == .image { return .figure }
        if name.contains("tp") || name.contains("td") || name.contains("sujet") || name.contains("lab") { return .lab }
        if name.contains("cours") || name.contains("cm") || name.contains("chap") || name.contains("slides") { return .lecture }
        if name.contains("arxiv") || name.contains("paper") || name.contains("article") || name.contains("doi") { return .paper }
        return .other
    }
}

@Model
final class ImportedFile {
    var fileName: String
    /// Chemin relatif à la racine du stockage (Vault ou conteneur local).
    var relativePath: String
    var storageRaw: String
    var kindRaw: String
    var categoryRaw: String
    var byteSize: Int
    var pageCount: Int?
    var importedAt: Date
    var course: Course?

    init(fileName: String, relativePath: String, storage: FileStorage, kind: FileKind,
         category: FileCategory, byteSize: Int, pageCount: Int?, importedAt: Date = .now) {
        self.fileName = fileName
        self.relativePath = relativePath
        self.storageRaw = storage.rawValue
        self.kindRaw = kind.rawValue
        self.categoryRaw = category.rawValue
        self.byteSize = byteSize
        self.pageCount = pageCount
        self.importedAt = importedAt
    }

    var storage: FileStorage { FileStorage(rawValue: storageRaw) ?? .local }
    var kind: FileKind { FileKind(rawValue: kindRaw) ?? .other }
    var category: FileCategory {
        get { FileCategory(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }
}

/// Événement Google à supprimer à la prochaine synchronisation (devoir supprimé ou désynchronisé).
@Model
final class CalendarTombstone {
    var eventID: String
    var calendarID: String
    var createdAt: Date

    init(eventID: String, calendarID: String, createdAt: Date = .now) {
        self.eventID = eventID
        self.calendarID = calendarID
        self.createdAt = createdAt
    }
}

enum ModelSchema {
    static let models: [any PersistentModel.Type] = [
        Course.self, Assessment.self, TodoItem.self, Assignment.self, CachedEvent.self, CalendarTombstone.self,
        ImportedFile.self,
    ]
}
