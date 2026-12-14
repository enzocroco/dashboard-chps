import SwiftUI

/// Fiche matière : identité de l'UE, modalités d'évaluation, To-Do et devoirs à venir.
struct CourseDetailView: View {
    @Environment(AppRouter.self) private var router
    @Environment(FileLibrary.self) private var library
    @Environment(MoodleService.self) private var moodle
    let course: Course
    let namespace: Namespace.ID

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                HStack {
                    Button {
                        router.closeCourse()
                    } label: {
                        Label("Matières", systemImage: "chevron.left")
                    }
                    .buttonStyle(.tactile(.ghost, size: .small))
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Retour aux matières (⌘[)")
                    Spacer()
                }
                .padding(.bottom, -DS.Space.xs)

                CourseHeaderCard(course: course, namespace: namespace)

                HStack(alignment: .top, spacing: DS.Space.md) {
                    CourseTodoPanel(course: course)
                        .frame(maxWidth: .infinity)
                        .layoutPriority(1)
                    VStack(spacing: DS.Space.md) {
                        UpcomingAssignmentsCard(course: course)
                        AssessmentsCard(course: course)
                    }
                    .frame(width: 344)
                }

                HStack(alignment: .top, spacing: DS.Space.md) {
                    CourseNotesCard(course: course)
                        .frame(minWidth: 320, maxWidth: .infinity)
                    CourseFilesCard(course: course)
                        .frame(minWidth: 320, maxWidth: .infinity)
                }

                if moodle.isConnected {
                    CourseMoodleCard(course: course)
                }
            }
            .padding(DS.Space.xxl)
            .frame(maxWidth: 1280, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .fileDropZone(for: course)
        .overlay(alignment: .bottom) {
            if let message = library.lastImportMessage {
                ImportToast(message: message) { library.clearMessage() }
                    .padding(.bottom, DS.Space.xl)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .motion(DS.Motion.panel, value: library.lastImportMessage)
    }
}

/// Confirmation d'import, masquée automatiquement.
struct ImportToast: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(DS.Palette.success)
            Text(message)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.ink)
                .lineLimit(2)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle(diameter: 20))
        }
        .padding(.horizontal, DS.Space.md)
        .frame(minHeight: 40)
        .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceRaised)
        .floatingShadow()
        .task(id: message) {
            try? await Task.sleep(for: .seconds(5))
            onDismiss()
        }
    }
}

// MARK: - En-tête

private struct CourseHeaderCard: View {
    @Environment(AppRouter.self) private var router
    let course: Course
    let namespace: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            HStack(alignment: .top, spacing: DS.Space.md) {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    HStack(spacing: DS.Space.xs) {
                        CourseCodeLabel(code: course.code, tint: course.tint)
                        Tag(text: "\(course.semester.level) · \(course.semester.rawValue)")
                    }
                    Text(course.title)
                        .font(DS.Typography.pageTitle)
                        .foregroundStyle(DS.Palette.ink)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(course.ects)")
                        .font(DS.Typography.metric)
                        .foregroundStyle(DS.Palette.ink)
                    Text("crédits ECTS")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
                Button {
                    router.editCourse(course.code)
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.icon)
                .help("Modifier l'UE")
            }

            HStack(spacing: DS.Space.xl) {
                meta(symbol: "person", text: course.teachers.isEmpty ? "Enseignant à renseigner" : course.teachers.joined(separator: ", "),
                     muted: course.teachers.isEmpty)
                meta(symbol: "mappin.and.ellipse", text: course.rooms.isEmpty ? "Salle à renseigner" : course.rooms.joined(separator: ", "),
                     muted: course.rooms.isEmpty)
                Spacer()
            }

            WeightBar(assessments: course.sortedAssessments, tint: course.tint)
        }
        .padding(DS.Space.xl)
        .background {
            RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .fill(DS.Palette.surface)
                .matchedGeometryEffect(id: "course-\(course.code)", in: namespace)
        }
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .strokeBorder(DS.Palette.hairline, lineWidth: DS.Stroke.hairline)
        )
        .overlay(alignment: .leading) {
            // Liseré de couleur de l'UE : seule touche de teinte de l'en-tête.
            Capsule()
                .fill(course.tint.color)
                .frame(width: 4)
                .padding(.vertical, DS.Space.xl)
        }
    }

    private func meta(symbol: String, text: String, muted: Bool) -> some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 18)
            Text(text)
                .font(DS.Typography.body)
        }
        .foregroundStyle(muted ? DS.Palette.inkTertiary : DS.Palette.inkSecondary)
    }
}

/// Répartition CC / TP / CT sur une barre segmentée.
private struct WeightBar: View {
    let assessments: [Assessment]
    let tint: CourseTint

    var body: some View {
        let total = assessments.reduce(0) { $0 + $1.weight }
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            if assessments.isEmpty || total == 0 {
                Text("Modalités d'évaluation à renseigner")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
            } else {
                GeometryReader { proxy in
                    HStack(spacing: DS.Space.xxs) {
                        ForEach(Array(assessments.enumerated()), id: \.offset) { index, assessment in
                            Capsule()
                                .fill(tint.color.opacity(1 - Double(index) * 0.28))
                                .frame(width: max(0, (proxy.size.width - DS.Space.xxs * CGFloat(assessments.count - 1))
                                    * assessment.weight / total))
                        }
                    }
                }
                .frame(height: 8)

                HStack(spacing: DS.Space.lg) {
                    ForEach(Array(assessments.enumerated()), id: \.offset) { index, assessment in
                        HStack(spacing: DS.Space.xs) {
                            Circle()
                                .fill(tint.color.opacity(1 - Double(index) * 0.28))
                                .frame(width: 8, height: 8)
                            Text(assessment.kind.rawValue)
                                .font(DS.Typography.codeSmall)
                                .foregroundStyle(DS.Palette.ink)
                            Text(assessment.weight / total, format: .percent.precision(.fractionLength(0)))
                                .font(DS.Typography.caption)
                                .monospacedDigit()
                                .foregroundStyle(DS.Palette.inkSecondary)
                        }
                        .help(assessment.kind.name)
                    }
                }
            }
        }
    }
}

// MARK: - Devoirs à venir

private struct UpcomingAssignmentsCard: View {
    @Environment(AppRouter.self) private var router
    let course: Course

    var body: some View {
        DashboardCard(title: "Devoirs à venir") {
            HStack(spacing: DS.Space.xs) {
                CountBadge(count: course.upcomingAssignments.count,
                           emphasized: course.upcomingAssignments.contains(where: \.isUrgent))
                Button {
                    router.newAssignment(courseCode: course.code)
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(IconButtonStyle(diameter: 24))
                .help("Nouveau devoir pour \(course.code) (⌘N)")
            }
        } content: {
            if course.upcomingAssignments.isEmpty {
                Text("Rien à rendre pour l'instant.")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkTertiary)
            } else {
                VStack(spacing: DS.Space.xxs) {
                    ForEach(course.upcomingAssignments) { assignment in
                        AssignmentRow(assignment: assignment)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AssignmentRow: View {
    @Environment(AppRouter.self) private var router
    let assignment: Assignment
    @State private var isHovered = false

    var body: some View {
        Button {
            router.editAssignment(assignment)
        } label: {
            rowContent
        }
        .buttonStyle(.plain)
    }

    private var rowContent: some View {
        HStack(spacing: DS.Space.sm) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(assignment.title)
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                HStack(spacing: DS.Space.xs) {
                    Tag(text: assignment.kind.rawValue, tone: assignment.isUrgent ? .accent : .neutral)
                    Text(DateText.dayMonthTime(assignment.dueDate))
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(assignment.isUrgent ? DS.Palette.accent : DS.Palette.inkTertiary)
                }
            }
            Spacer(minLength: 0)
            if assignment.priority == .high {
                Image(systemName: "exclamationmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(DS.Palette.accent)
                    .frame(width: 18)
                    .help("Priorité haute")
            }
            SyncStateIcon(assignment: assignment)
        }
        .padding(.horizontal, DS.Space.sm)
        .padding(.vertical, DS.Space.xs)
        .hoverRow(isHovered: $isHovered)
    }
}

// MARK: - Évaluations

private struct AssessmentsCard: View {
    let course: Course

    var body: some View {
        DashboardCard(title: "Évaluations", subtitle: "Simulateur complet en Phase 4") {
            Text(course.provisionalAverage.map { "\(GradeText.format($0)) / 20" } ?? "—")
                .font(DS.Typography.bodyEmphasis)
                .monospacedDigit()
                .foregroundStyle(course.provisionalAverage == nil ? DS.Palette.inkTertiary : DS.Palette.ink)
        } content: {
            if course.assessments.isEmpty {
                Text("Aucune modalité définie. Ajoute-les depuis l'éditeur de l'UE.")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkTertiary)
            } else {
                VStack(spacing: 0) {
                    ForEach(course.sortedAssessments) { assessment in
                        GradeRow(assessment: assessment)
                        if assessment.id != course.sortedAssessments.last?.id {
                            Divider().overlay(DS.Palette.hairline)
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GradeRow: View {
    @Bindable var assessment: Assessment

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            Text(assessment.kind.rawValue)
                .font(DS.Typography.code)
                .foregroundStyle(DS.Palette.ink)
                .frame(width: 28, alignment: .leading)
            Text(assessment.kind.name)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.inkSecondary)
                .lineLimit(1)
            Spacer()
            Text(assessment.weight, format: .percent.precision(.fractionLength(0)))
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Palette.inkTertiary)
            TextField("—", value: $assessment.grade,
                      format: .number.precision(.fractionLength(0...2)).locale(DS.locale))
                .textFieldStyle(.plain)
                .font(DS.Typography.bodyEmphasis)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: 48, height: 24)
                .padding(.horizontal, DS.Space.xxs)
                .cardSurface(radius: DS.Radius.badge, fill: DS.Palette.surfaceRaised)
                .help("Note sur 20")
            Text("/20")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.inkTertiary)
        }
        .frame(height: 40)
    }
}
