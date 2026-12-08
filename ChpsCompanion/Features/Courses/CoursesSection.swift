import SwiftUI

/// Section Matières : grille des UE ou fiche ouverte, avec transition continue entre les deux.
struct CoursesSection: View {
    @Environment(AppRouter.self) private var router
    let courses: [Course]

    @Namespace private var namespace

    var body: some View {
        Group {
            if let code = router.openCourseCode, let course = courses.first(where: { $0.code == code }) {
                CourseDetailView(course: course, namespace: namespace)
                    .transition(.opacity)
            } else {
                CoursesGrid(courses: courses, namespace: namespace)
                    .transition(.opacity)
            }
        }
        .motion(DS.Motion.panel, value: router.openCourseCode)
    }
}

private struct CoursesGrid: View {
    @Environment(AppRouter.self) private var router
    let courses: [Course]
    let namespace: Namespace.ID

    private var semesterCourses: [Course] { courses.filter { $0.semester == router.semester } }
    private var ects: Int { semesterCourses.reduce(0) { $0 + $1.ects } }

    var body: some View {
        @Bindable var router = router

        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                HStack(alignment: .center, spacing: DS.Space.md) {
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text("Matières")
                            .font(DS.Typography.pageTitle)
                            .foregroundStyle(DS.Palette.ink)
                        Text("\(router.semester.level) · \(semesterCourses.count) UE · \(ects) / \(SemesterCode.expectedECTS) ECTS")
                            .font(DS.Typography.body)
                            .monospacedDigit()
                            .foregroundStyle(ects == SemesterCode.expectedECTS ? DS.Palette.inkSecondary : DS.Palette.accent)
                    }
                    Spacer()
                    PillPicker(options: SemesterCode.allCases, selection: $router.semester) {
                        Text($0.rawValue).monospacedDigit()
                    }
                    Button {
                        router.newCourse()
                    } label: {
                        Label("Nouvelle UE", systemImage: "plus")
                    }
                    .buttonStyle(.tactile(.primary))
                }

                if semesterCourses.isEmpty {
                    ContentUnavailableView {
                        Label("Aucune UE en \(router.semester.rawValue)", systemImage: "books.vertical")
                            .foregroundStyle(DS.Palette.inkSecondary)
                    } description: {
                        Text("Ajoute les unités d'enseignement de ce semestre pour suivre tâches et rendus.")
                    } actions: {
                        Button("Ajouter une UE") { router.newCourse() }
                            .buttonStyle(.tactile(.primary))
                    }
                    .frame(maxWidth: .infinity, minHeight: 320)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 288), spacing: DS.Space.md)],
                              spacing: DS.Space.md) {
                        ForEach(semesterCourses) { course in
                            CourseCard(course: course, namespace: namespace)
                        }
                    }
                }
            }
            .padding(DS.Space.xxl)
            .frame(maxWidth: 1280, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .motion(DS.Motion.panel, value: router.semester)
    }
}

// MARK: - Carte UE

private struct CourseCard: View {
    @Environment(AppRouter.self) private var router
    let course: Course
    let namespace: Namespace.ID

    @State private var isHovered = false

    var body: some View {
        Button {
            router.open(courseCode: course.code, semester: course.semester)
        } label: {
            VStack(alignment: .leading, spacing: DS.Space.md) {
                HStack(spacing: DS.Space.xs) {
                    CourseCodeLabel(code: course.code, tint: course.tint)
                    Spacer()
                    Text("\(course.ects) ECTS")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkSecondary)
                }

                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(course.title)
                        .font(DS.Typography.cardTitle)
                        .foregroundStyle(DS.Palette.ink)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                    Text(metaLine)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .lineLimit(1)
                }

                nextDeadline

                HStack(spacing: DS.Space.sm) {
                    ProgressBar(progress: course.todoProgress, tint: course.tint.color, height: 8)
                    Text("\(course.openTodos.count) à faire")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkSecondary)
                        .fixedSize()
                }
            }
            .padding(DS.Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .fill(isHovered ? DS.Palette.surfaceRaised : DS.Palette.surface)
                    .matchedGeometryEffect(id: "course-\(course.code)", in: namespace)
            }
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(isHovered ? DS.Palette.strokeStrong : DS.Palette.hairline,
                                  lineWidth: DS.Stroke.hairline)
            )
            .overlay(alignment: .topTrailing) {
                if isHovered {
                    Button {
                        router.editCourse(course.code)
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.icon)
                    .help("Modifier l'UE")
                    .padding(DS.Space.sm)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        }
        .buttonStyle(CardPressStyle())
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
    }

    private var metaLine: String {
        let teachers = course.teachers.isEmpty ? "Enseignant à renseigner" : course.teachers.joined(separator: ", ")
        guard let room = course.rooms.first else { return teachers }
        return "\(teachers) · \(room)"
    }

    @ViewBuilder
    private var nextDeadline: some View {
        if let next = course.nextAssignment {
            HStack(spacing: DS.Space.xs) {
                Tag(text: next.kind.rawValue, tone: next.isUrgent ? .accent : .neutral)
                Text(next.title)
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: DS.Space.xs)
                Text(DateText.relativeDay(next.dueDate))
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(next.isUrgent ? DS.Palette.accent : DS.Palette.inkSecondary)
            }
        } else {
            Text("Aucun rendu à venir")
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.inkTertiary)
                .frame(height: 20)
        }
    }
}

/// Pression tactile pour une carte entière.
struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .motion(DS.Motion.micro, value: configuration.isPressed)
    }
}
