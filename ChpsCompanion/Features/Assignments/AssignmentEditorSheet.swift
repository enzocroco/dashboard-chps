import SwiftData
import SwiftUI

/// Création / modification d'un devoir (⌘N).
struct AssignmentEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(CalendarSyncEngine.self) private var sync
    @Query(sort: \Course.code) private var courses: [Course]

    let assignment: Assignment?
    let preselectedCourseCode: String?

    @State private var title = ""
    @State private var courseCode: String?
    @State private var kind: AssignmentKind = .tp
    @State private var dueDate = AssignmentEditorSheet.defaultDueDate()
    @State private var priority: AssignmentPriority = .normal
    @State private var submitURL = ""
    @State private var instructions = ""
    @State private var syncToCalendar = true
    @State private var reminderMinutes = 1440
    @State private var didLoad = false
    @FocusState private var isTitleFocused: Bool

    private static let reminderOptions: [(Int, String)] = [
        (0, "Aucun"), (15, "15 min avant"), (60, "1 h avant"), (180, "3 h avant"),
        (1440, "1 jour avant"), (2880, "2 jours avant"), (10_080, "1 semaine avant"),
    ]

    private var isEditing: Bool { assignment != nil }
    private var selectedCourse: Course? { courses.first { $0.code == courseCode } }
    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && selectedCourse != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(isEditing ? "Modifier le devoir" : "Nouveau devoir")
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Palette.ink)
                Spacer()
                if let selectedCourse {
                    CourseCodeLabel(code: selectedCourse.code, tint: selectedCourse.tint)
                }
            }
            .padding(DS.Space.xl)

            if courses.isEmpty {
                Text("Crée d'abord une UE : chaque devoir est rattaché à une matière.")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkSecondary)
                    .padding(.horizontal, DS.Space.xl)
            } else {
                form
            }

            Divider().overlay(DS.Palette.hairline).padding(.top, DS.Space.xl)

            HStack(spacing: DS.Space.sm) {
                if isEditing, let assignment {
                    SyncStateIcon(assignment: assignment)
                    if let error = assignment.lastSyncError, assignment.syncState == .failed {
                        Text(error)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.accent)
                            .lineLimit(1)
                            .help(error)
                    }
                }
                Spacer()
                Button("Annuler") { dismiss() }
                    .buttonStyle(.tactile(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "Enregistrer" : "Ajouter le devoir", action: save)
                    .buttonStyle(.tactile(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(DS.Space.lg)
        }
        .frame(width: 600)
        .background(DS.Palette.surface)
        .onAppear(perform: load)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            labeled("Titre") {
                TextField("TP 3 — Produit matrice-vecteur distribué", text: $title)
                    .textFieldStyle(.plain)
                    .font(DS.Typography.body)
                    .focused($isTitleFocused)
                    .fieldChrome()
            }

            HStack(alignment: .top, spacing: DS.Space.md) {
                labeled("Matière") {
                    Menu {
                        ForEach(courses) { course in
                            Button("\(course.code) — \(course.title)") { courseCode = course.code }
                        }
                    } label: {
                        HStack(spacing: DS.Space.xs) {
                            if let selectedCourse {
                                Circle().fill(selectedCourse.tint.color).frame(width: 8, height: 8)
                                Text(selectedCourse.code).font(DS.Typography.code)
                                Text(selectedCourse.title).lineLimit(1)
                            } else {
                                Text("Choisir une UE").foregroundStyle(DS.Palette.inkTertiary)
                            }
                        }
                        .font(DS.Typography.body)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fieldChrome()
                }
                labeled("Échéance") {
                    DatePicker("Échéance", selection: $dueDate, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .environment(\.locale, DS.locale)
                        .frame(height: 32)
                }
                .frame(width: 200)
            }

            HStack(alignment: .top, spacing: DS.Space.md) {
                labeled("Type") {
                    PillPicker(options: AssignmentKind.allCases, selection: $kind, size: .small) {
                        Text($0.rawValue)
                    }
                }
                labeled("Priorité") {
                    PillPicker(options: AssignmentPriority.allCases, selection: $priority, size: .small) {
                        Text($0.name)
                    }
                }
                .frame(width: 216)
            }

            labeled("Lien de rendu") {
                TextField("https://moodle.univ-reims.fr/… ou dépôt Git", text: $submitURL)
                    .textFieldStyle(.plain)
                    .font(DS.Typography.code)
                    .fieldChrome()
            }

            labeled("Consignes") {
                TextEditor(text: $instructions)
                    .font(DS.Typography.body)
                    .scrollContentBackground(.hidden)
                    .padding(DS.Space.xs)
                    .frame(height: 88)
                    .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceRaised)
            }

            calendarSection
        }
        .padding(.horizontal, DS.Space.xl)
    }

    private var calendarSection: some View {
        HStack(alignment: .center, spacing: DS.Space.md) {
            Toggle(isOn: $syncToCalendar) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text("Ajouter à Google Calendar")
                        .font(DS.Typography.bodyEmphasis)
                        .foregroundStyle(DS.Palette.ink)
                    Text(calendarHint)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            Spacer()
            Picker("Rappel", selection: $reminderMinutes) {
                ForEach(Self.reminderOptions, id: \.0) { option in
                    Text(option.1).tag(option.0)
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(!syncToCalendar)
        }
        .padding(DS.Space.md)
        .cardSurface(radius: DS.Radius.row, fill: DS.Palette.surfaceRaised)
    }

    private var calendarHint: String {
        guard sync.isSignedIn else { return "Google non connecté : l'envoi se fera dès la connexion (Réglages)." }
        if let calendar = sync.targetCalendar { return "Dans « \(calendar.summary) », couleur de l'UE, rappel au choix." }
        return "Choisis un calendrier cible dans les Réglages."
    }

    private func labeled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            SectionLabel(text: label)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Actions

    private static func defaultDueDate() -> Date {
        let calendar = DS.calendar
        let inAWeek = calendar.date(byAdding: .day, value: 7, to: .now) ?? .now
        return calendar.date(bySettingHour: 23, minute: 59, second: 0, of: inAWeek) ?? inAWeek
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        if let assignment {
            title = assignment.title
            courseCode = assignment.course?.code
            kind = assignment.kind
            dueDate = assignment.dueDate
            priority = assignment.priority
            submitURL = assignment.submitURL ?? ""
            instructions = assignment.instructions
            syncToCalendar = assignment.syncToCalendar
            reminderMinutes = assignment.reminderMinutes
        } else {
            courseCode = preselectedCourseCode ?? courses.first?.code
            syncToCalendar = sync.syncByDefault
            reminderMinutes = sync.defaultReminderMinutes
            isTitleFocused = true
        }
    }

    private func save() {
        guard canSave, let selectedCourse else { return }
        let target: Assignment
        if let assignment {
            target = assignment
        } else {
            target = Assignment(title: "", kind: kind, dueDate: dueDate)
            modelContext.insert(target)
        }
        target.title = title.trimmingCharacters(in: .whitespaces)
        target.course = selectedCourse
        target.kind = kind
        target.dueDate = dueDate
        target.priority = priority
        let link = submitURL.trimmingCharacters(in: .whitespaces)
        target.submitURL = link.isEmpty ? nil : link
        target.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        target.syncToCalendar = syncToCalendar
        target.reminderMinutes = reminderMinutes
        sync.assignmentDidChange(target)
        dismiss()
    }
}

private extension View {
    /// Habillage commun des champs de saisie.
    func fieldChrome() -> some View {
        padding(.horizontal, DS.Space.sm)
            .frame(height: 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceRaised)
    }
}
