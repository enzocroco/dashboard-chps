import SwiftData
import SwiftUI

struct SidebarView: View {
    @Environment(AppRouter.self) private var router
    @Environment(MoodleService.self) private var moodle
    @Environment(MailService.self) private var mail
    @Environment(GradesService.self) private var grades
    @Query(filter: #Predicate<Assignment> { !$0.isSubmitted }) private var pendingAssignments: [Assignment]

    let courses: [Course]

    @Namespace private var selection

    private var semesterCourses: [Course] {
        courses.filter { $0.semester == router.semester }
    }

    var body: some View {
        @Bindable var router = router

        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                header

                PillPicker(options: SemesterCode.allCases, selection: $router.semester, size: .small) { semester in
                    Text(semester.rawValue).monospacedDigit()
                }

                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    SectionLabel(text: "Espace").padding(.horizontal, DS.Space.sm).padding(.bottom, DS.Space.xxs)
                    ForEach(AppSection.allCases) { section in
                        SidebarRow(
                            symbol: section.symbol,
                            title: section.title,
                            badge: badge(for: section),
                            shortcut: section.shortcutLabel,
                            isSelected: router.section == section && router.openCourseCode == nil,
                            namespace: selection
                        ) {
                            router.go(section)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    HStack {
                        SectionLabel(text: "Matières · \(router.semester.level) \(router.semester.rawValue)")
                        Spacer()
                        Button {
                            router.newCourse()
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(IconButtonStyle(diameter: 20))
                        .help("Nouvelle UE (⇧⌘N)")
                    }
                    .padding(.horizontal, DS.Space.sm)
                    .padding(.bottom, DS.Space.xxs)

                    if semesterCourses.isEmpty {
                        Text("Aucune UE en \(router.semester.rawValue)")
                            .font(DS.Typography.body)
                            .foregroundStyle(DS.Palette.inkTertiary)
                            .padding(.horizontal, DS.Space.sm)
                            .frame(height: 32)
                    } else {
                        ForEach(semesterCourses) { course in
                            SidebarCourseRow(
                                course: course,
                                isSelected: router.openCourseCode == course.code,
                                namespace: selection
                            ) {
                                router.open(courseCode: course.code, semester: course.semester)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, DS.Space.sm)
            .padding(.vertical, DS.Space.md)
            .motion(DS.Motion.micro, value: router.section)
            .motion(DS.Motion.micro, value: router.openCourseCode)
        }
        .scrollIndicators(.never)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            CommandPaletteHint { router.toggleCommandPalette() }
                .padding(DS.Space.sm)
        }
        .background(DS.Palette.sidebar.ignoresSafeArea())
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text("Master CHPS")
                .font(DS.Typography.cardTitle)
                .foregroundStyle(DS.Palette.ink)
            Text("URCA · Reims")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.inkTertiary)
        }
        .padding(.horizontal, DS.Space.sm)
    }

    private func badge(for section: AppSection) -> Int? {
        switch section {
        case .courses: semesterCourses.isEmpty ? nil : semesterCourses.count
        case .assignments: pendingAssignments.isEmpty ? nil : pendingAssignments.count
        case .moodle: moodle.unreadCount > 0 ? moodle.unreadCount : nil
        case .mail: mail.inboxUnread > 0 ? mail.inboxUnread : nil
        case .grades: grades.lastNewGrades.isEmpty ? nil : grades.lastNewGrades.count
        case .dashboard, .calendar, .library: nil
        }
    }
}

// MARK: - Lignes

private struct SidebarRow: View {
    let symbol: String
    let title: String
    let badge: Int?
    let shortcut: String
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 13, weight: .regular))
                    .frame(width: 18)
                Text(title)
                    .font(isSelected ? DS.Typography.bodyEmphasis : DS.Typography.body)
                Spacer(minLength: DS.Space.xs)
                if isHovered && !isSelected {
                    Text(shortcut)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .transition(.opacity)
                } else if let badge {
                    CountBadge(count: badge)
                }
            }
            .foregroundStyle(isSelected || isHovered ? DS.Palette.ink : DS.Palette.inkSecondary)
            .padding(.horizontal, DS.Space.sm)
            .frame(height: 32)
            .background { SelectionBackground(isSelected: isSelected, isHovered: isHovered, namespace: namespace) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
    }
}

private struct SidebarCourseRow: View {
    let course: Course
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.sm) {
                Circle()
                    .fill(course.tint.color)
                    .frame(width: 8, height: 8)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 0) {
                    Text(course.code)
                        .font(DS.Typography.codeSmall)
                        .foregroundStyle(DS.Palette.inkTertiary)
                    Text(course.title)
                        .font(isSelected ? DS.Typography.bodyEmphasis : DS.Typography.body)
                        .foregroundStyle(isSelected || isHovered ? DS.Palette.ink : DS.Palette.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: DS.Space.xs)
                let open = course.openTodos.count
                if open > 0 {
                    CountBadge(count: open)
                }
            }
            .padding(.horizontal, DS.Space.sm)
            .frame(height: 44)
            .background { SelectionBackground(isSelected: isSelected, isHovered: isHovered, namespace: namespace) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
        .help("\(course.code) — \(course.title)")
    }
}

/// Sélection qui glisse d'une ligne à l'autre (surface surélevée, comme les références).
private struct SelectionBackground: View {
    let isSelected: Bool
    let isHovered: Bool
    let namespace: Namespace.ID

    var body: some View {
        if isSelected {
            RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                .fill(DS.Palette.surfaceRaised)
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                        .strokeBorder(DS.Palette.hairline, lineWidth: DS.Stroke.hairline)
                )
                .floatingShadow()
                .matchedGeometryEffect(id: "sidebar-selection", in: namespace)
        } else if isHovered {
            RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                .fill(DS.Palette.hoverFill)
        }
    }
}

private struct CommandPaletteHint: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: "magnifyingglass")
                    .frame(width: 18)
                Text("Rechercher, aller à…")
                    .font(DS.Typography.body)
                Spacer()
                Keycap(text: "⌘K")
            }
            .foregroundStyle(isHovered ? DS.Palette.ink : DS.Palette.inkSecondary)
            .padding(.horizontal, DS.Space.sm)
            .frame(height: 36)
            .cardSurface(radius: DS.Radius.field,
                         fill: isHovered ? DS.Palette.surfaceRaised : DS.Palette.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
    }
}
