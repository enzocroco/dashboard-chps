import SwiftData
import SwiftUI

/// Création / modification d'une UE.
struct CourseEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSyncEngine.self) private var sync

    let course: Course?
    let existingCodes: Set<String>

    @State private var code = ""
    @State private var title = ""
    @State private var semester: SemesterCode = .s7
    @State private var ects = 6
    @State private var tint: CourseTint = .sage
    @State private var teachers = ""
    @State private var rooms = ""
    @State private var keywords = ""
    @State private var weights: [AssessmentKind: Int] = [.cc: 40, .tp: 0, .ct: 60]
    @State private var isConfirmingDelete = false

    @Namespace private var swatch

    private var isEditing: Bool { course != nil }
    private var trimmedCode: String { code.trimmingCharacters(in: .whitespaces).uppercased() }
    private var weightTotal: Int { weights.values.reduce(0, +) }

    private var codeError: String? {
        if trimmedCode.isEmpty { return nil }
        if trimmedCode != course?.code && existingCodes.contains(trimmedCode) { return "Ce code existe déjà" }
        return nil
    }

    private var canSave: Bool {
        !trimmedCode.isEmpty && codeError == nil
            && !title.trimmingCharacters(in: .whitespaces).isEmpty
            && weightTotal == 100
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isEditing ? "Modifier l'UE" : "Nouvelle UE")
                .font(DS.Typography.title)
                .foregroundStyle(DS.Palette.ink)
                .padding(DS.Space.xl)

            VStack(alignment: .leading, spacing: DS.Space.lg) {
                HStack(alignment: .top, spacing: DS.Space.md) {
                    field("Code", error: codeError) {
                        TextField("CHPS-701", text: $code)
                            .font(DS.Typography.code)
                    }
                    .frame(width: 136)
                    field("Intitulé") {
                        TextField("Programmation parallèle", text: $title)
                    }
                }

                HStack(alignment: .top, spacing: DS.Space.md) {
                    labeled("Semestre") {
                        PillPicker(options: SemesterCode.allCases, selection: $semester, size: .small) {
                            Text($0.rawValue).monospacedDigit()
                        }
                    }
                    labeled("Crédits ECTS") {
                        HStack(spacing: DS.Space.xs) {
                            Text("\(ects)")
                                .font(DS.Typography.bodyEmphasis)
                                .monospacedDigit()
                                .frame(width: 24)
                            Stepper("ECTS", value: $ects, in: 1...30)
                                .labelsHidden()
                        }
                        .frame(height: 32)
                    }
                    Spacer()
                }

                labeled("Couleur") {
                    HStack(spacing: DS.Space.sm) {
                        ForEach(CourseTint.allCases) { option in
                            Button {
                                tint = option
                            } label: {
                                Circle()
                                    .fill(option.color)
                                    .frame(width: 20, height: 20)
                                    .padding(DS.Space.xxs)
                                    .background {
                                        if tint == option {
                                            Circle()
                                                .strokeBorder(DS.Palette.ink, lineWidth: 1.5)
                                                .matchedGeometryEffect(id: "ring", in: swatch)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .help(option.name)
                            .accessibilityLabel(option.name)
                        }
                    }
                    .motion(DS.Motion.micro, value: tint)
                }

                HStack(alignment: .top, spacing: DS.Space.md) {
                    field("Enseignant(s)", hint: "Séparés par des virgules") {
                        TextField("Nom, Nom", text: $teachers)
                    }
                    field("Salle(s)", hint: "Séparées par des virgules") {
                        TextField("Moulin de la Housse", text: $rooms)
                    }
                }

                field("Mots-clés emploi du temps", hint: "Rattache les cours ADE / Google à cette UE (ex. « Prog. parallèle, MPI »)") {
                    TextField("Séparés par des virgules", text: $keywords)
                }

                labeled("Coefficients") {
                    HStack(spacing: DS.Space.md) {
                        ForEach(AssessmentKind.allCases) { kind in
                            HStack(spacing: DS.Space.xs) {
                                Text(kind.rawValue)
                                    .font(DS.Typography.code)
                                    .foregroundStyle(DS.Palette.ink)
                                    .help(kind.name)
                                TextField("0", value: binding(for: kind), format: .number)
                                    .textFieldStyle(.plain)
                                    .font(DS.Typography.bodyEmphasis)
                                    .monospacedDigit()
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 32, height: 28)
                                    .padding(.horizontal, DS.Space.xs)
                                    .cardSurface(radius: DS.Radius.badge, fill: DS.Palette.surfaceRaised)
                                Text("%")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Palette.inkTertiary)
                            }
                        }
                        Spacer()
                        Text("Total \(weightTotal) %")
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(weightTotal == 100 ? DS.Palette.success : DS.Palette.accent)
                            .contentTransition(.numericText())
                    }
                }
            }
            .padding(.horizontal, DS.Space.xl)

            Divider().overlay(DS.Palette.hairline).padding(.top, DS.Space.xl)

            HStack(spacing: DS.Space.sm) {
                if isEditing {
                    Button("Supprimer l'UE", role: .destructive) { isConfirmingDelete = true }
                        .buttonStyle(.tactile(.ghost))
                }
                Spacer()
                Button("Annuler") { dismiss() }
                    .buttonStyle(.tactile(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "Enregistrer" : "Créer l'UE", action: save)
                    .buttonStyle(.tactile(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(DS.Space.lg)
        }
        .frame(width: 560)
        .background(DS.Palette.surface)
        .textFieldStyle(.plain)
        .onAppear(perform: load)
        .confirmationDialog("Supprimer \(course?.code ?? "cette UE") ?", isPresented: $isConfirmingDelete) {
            Button("Supprimer l'UE et ses tâches", role: .destructive, action: deleteCourse)
        } message: {
            Text("Les tâches, devoirs et notes associés seront aussi supprimés.")
        }
    }

    // MARK: Champs

    private func field<Content: View>(_ label: String, hint: String? = nil, error: String? = nil,
                                      @ViewBuilder content: () -> Content) -> some View {
        labeled(label) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                content()
                    .font(DS.Typography.body)
                    .padding(.horizontal, DS.Space.sm)
                    .frame(height: 32)
                    .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceRaised,
                                 stroke: error == nil ? DS.Palette.hairline : DS.Palette.accent)
                if let message = error ?? hint {
                    Text(message)
                        .font(DS.Typography.caption)
                        .foregroundStyle(error == nil ? DS.Palette.inkTertiary : DS.Palette.accent)
                }
            }
        }
    }

    private func labeled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            SectionLabel(text: label)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func binding(for kind: AssessmentKind) -> Binding<Int> {
        Binding(
            get: { weights[kind] ?? 0 },
            set: { weights[kind] = min(max($0, 0), 100) }
        )
    }

    // MARK: Actions

    private func load() {
        guard let course else { return }
        code = course.code
        title = course.title
        semester = course.semester
        ects = course.ects
        tint = course.tint
        teachers = course.teachers.joined(separator: ", ")
        rooms = course.rooms.joined(separator: ", ")
        keywords = course.calendarKeywords.joined(separator: ", ")
        var loaded: [AssessmentKind: Int] = [.cc: 0, .tp: 0, .ct: 0]
        for assessment in course.assessments {
            loaded[assessment.kind] = Int((assessment.weight * 100).rounded())
        }
        weights = loaded
    }

    private func save() {
        guard canSave else { return }
        let split: (String) -> [String] = {
            $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }

        let target: Course
        if let course {
            target = course
            target.code = trimmedCode
            target.title = title.trimmingCharacters(in: .whitespaces)
        } else {
            target = Course(code: trimmedCode, title: title.trimmingCharacters(in: .whitespaces),
                            ects: ects, semester: semester, tint: tint)
            modelContext.insert(target)
        }
        target.semester = semester
        target.ects = ects
        target.tint = tint
        target.teachers = split(teachers)
        target.rooms = split(rooms)
        target.calendarKeywords = split(keywords)

        // Met à jour les pondérations en conservant les notes déjà saisies.
        for kind in AssessmentKind.allCases {
            let weight = Double(weights[kind] ?? 0) / 100
            if let existing = target.assessments.first(where: { $0.kind == kind }) {
                if weight == 0 && existing.grade == nil {
                    modelContext.delete(existing)
                } else {
                    existing.weight = weight
                }
            } else if weight > 0 {
                let assessment = Assessment(kind: kind, weight: weight)
                modelContext.insert(assessment)
                assessment.course = target
            }
        }

        if router.openCourseCode == course?.code || course == nil {
            router.open(courseCode: target.code, semester: target.semester)
        }
        sync.courseDidChange(target)
        sync.rematchEvents()
        dismiss()
    }

    private func deleteCourse() {
        guard let course else { return }
        if router.openCourseCode == course.code { router.closeCourse() }
        for assignment in course.assignments { sync.assignmentWillBeDeleted(assignment) }
        modelContext.delete(course)
        dismiss()
    }
}
