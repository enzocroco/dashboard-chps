import Observation
import SwiftData
import SwiftUI

enum AppSection: String, CaseIterable, Identifiable, Sendable {
    case dashboard, courses, assignments, calendar, library, moodle, mail, grades

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: "Tableau de bord"
        case .courses: "Matières"
        case .assignments: "Devoirs"
        case .calendar: "Calendrier"
        case .library: "Bibliothèque"
        case .moodle: "Moodle"
        case .mail: "Mails"
        case .grades: "Notes"
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .courses: "books.vertical"
        case .assignments: "tray.full"
        case .calendar: "calendar"
        case .library: "folder"
        case .moodle: "graduationcap"
        case .mail: "envelope"
        case .grades: "list.number"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .dashboard: "1"
        case .courses: "2"
        case .assignments: "3"
        case .calendar: "4"
        case .library: "5"
        case .moodle: "6"
        case .mail: "7"
        case .grades: "8"
        }
    }

    var shortcutLabel: String {
        switch self {
        case .dashboard: "⌘1"
        case .courses: "⌘2"
        case .assignments: "⌘3"
        case .calendar: "⌘4"
        case .library: "⌘5"
        case .moodle: "⌘6"
        case .mail: "⌘7"
        case .grades: "⌘8"
        }
    }
}

/// Demande d'ouverture de l'éditeur d'UE (`courseCode == nil` : création).
struct CourseEditorRequest: Identifiable, Sendable {
    let id = UUID()
    let courseCode: String?
}

/// Demande d'ouverture de l'éditeur de devoir.
struct AssignmentEditorRequest: Identifiable {
    let id = UUID()
    /// Devoir existant à modifier (`nil` : création).
    let assignmentID: PersistentIdentifier?
    /// UE présélectionnée à la création.
    let courseCode: String?
}

/// Demande de dépôt de fichiers dans un devoir Moodle.
struct MoodleSubmissionRequest: Identifiable {
    let id = UUID()
    /// Lien du devoir (`/mod/assign/view.php?id=…`).
    let assignmentURL: URL
    let title: String
}

/// Demande d'ouverture d'une note du Vault.
struct NoteEditorRequest: Identifiable {
    let id = UUID()
    let path: String
    let startEditing: Bool
}

/// État de navigation global.
@MainActor
@Observable
final class AppRouter {
    var section: AppSection = .dashboard
    /// Fiche matière ouverte dans la section Matières.
    var openCourseCode: String?
    var semester: SemesterCode = .s7
    var isCommandPalettePresented = false
    var courseEditor: CourseEditorRequest?
    var assignmentEditor: AssignmentEditorRequest?
    var noteEditor: NoteEditorRequest?
    var pdfViewer: PDFViewerRequest?
    var moodleSubmission: MoodleSubmissionRequest?
    /// Bibliothèque : vue (fichiers / notes) et classement sélectionné.
    var libraryMode: LibraryMode = .files
    var libraryScope: LibraryScope = .all

    func go(_ section: AppSection) {
        self.section = section
        openCourseCode = nil
    }

    func open(courseCode: String, semester: SemesterCode) {
        self.semester = semester
        section = .courses
        openCourseCode = courseCode
    }

    /// Ouvre la bibliothèque, éventuellement filtrée sur une UE.
    func openLibrary(_ mode: LibraryMode, courseCode: String? = nil) {
        libraryMode = mode
        libraryScope = courseCode.map { .course($0) } ?? .all
        go(.library)
    }

    func closeCourse() {
        openCourseCode = nil
    }

    func newCourse() {
        courseEditor = CourseEditorRequest(courseCode: nil)
    }

    func editCourse(_ code: String) {
        courseEditor = CourseEditorRequest(courseCode: code)
    }

    /// ⌘N : nouveau devoir, rattaché à la fiche ouverte s'il y en a une.
    func newAssignment(courseCode: String? = nil) {
        assignmentEditor = AssignmentEditorRequest(assignmentID: nil, courseCode: courseCode ?? openCourseCode)
    }

    func editAssignment(_ assignment: Assignment) {
        assignmentEditor = AssignmentEditorRequest(assignmentID: assignment.persistentModelID, courseCode: nil)
    }

    func openNote(_ path: String, startEditing: Bool = false) {
        noteEditor = NoteEditorRequest(path: path, startEditing: startEditing)
    }

    /// Ouvre le dépôt Moodle si le lien est celui d'un devoir de cours.univ-reims.fr.
    func submitToMoodle(link: String?, title: String) {
        guard let link, let url = URL(string: link), MoodleLinks.isAssignment(url) else { return }
        moodleSubmission = MoodleSubmissionRequest(assignmentURL: url, title: title)
    }

    func toggleCommandPalette() {
        isCommandPalettePresented.toggle()
    }
}
