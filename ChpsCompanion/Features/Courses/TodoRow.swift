import SwiftData
import SwiftUI

/// Ligne de tâche : case animée, hachures si non planifiée, actions révélées au survol.
struct TodoRow: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router

    let item: TodoItem
    var showsCourse = false

    @State private var isHovered = false
    /// État visuel immédiat ; le modèle est mis à jour après l'animation de la coche.
    @State private var displayedDone: Bool?
    @State private var commitTask: Task<Void, Never>?

    private var isDone: Bool { displayedDone ?? item.isDone }

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            AnimatedCheckbox(isOn: isDone, tint: item.course?.tint.color ?? DS.Palette.ink, action: toggle)

            Text(item.title)
                .font(DS.Typography.body)
                .foregroundStyle(isDone ? DS.Palette.inkTertiary : DS.Palette.ink)
                .strikethrough(isDone, color: DS.Palette.inkTertiary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isHovered {
                HStack(spacing: DS.Space.xxs) {
                    scheduleMenu
                    Button(role: .destructive, action: delete) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(IconButtonStyle(diameter: 24))
                    .help("Supprimer")
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            if showsCourse, let course = item.course {
                Button {
                    router.open(courseCode: course.code, semester: course.semester)
                } label: {
                    CourseCodeLabel(code: course.code, tint: course.tint)
                }
                .buttonStyle(.plain)
            }

            if let due = item.dueDate {
                Text(DateText.relativeDay(due))
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(item.isOverdue ? DS.Palette.accent : DS.Palette.inkTertiary)
                    .frame(minWidth: 72, alignment: .trailing)
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 36)
        .background {
            if item.dueDate == nil && !isDone {
                Hatching(color: DS.Palette.ink.opacity(0.05), spacing: 8)
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous))
            }
        }
        .hoverRow(isHovered: $isHovered)
        .contextMenu {
            Button(isDone ? "Marquer à faire" : "Marquer terminée", action: toggle)
            Menu("Planifier") { scheduleOptions }
            Divider()
            Button("Supprimer", role: .destructive, action: delete)
        }
        .onDisappear { commitTask?.cancel() }
    }

    private var scheduleMenu: some View {
        Menu {
            scheduleOptions
        } label: {
            Image(systemName: "calendar")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(IconButtonStyle(diameter: 24))
        .fixedSize()
        .help("Planifier")
    }

    @ViewBuilder
    private var scheduleOptions: some View {
        Button("Aujourd'hui") { schedule(dayOffset: 0) }
        Button("Demain") { schedule(dayOffset: 1) }
        Button("Dans une semaine") { schedule(dayOffset: 7) }
        if item.dueDate != nil {
            Divider()
            Button("Retirer la date") { setDueDate(nil) }
        }
    }

    private func toggle() {
        let target = !isDone
        displayedDone = target
        commitTask?.cancel()
        // Laisse la coche se dessiner avant de déplacer la ligne dans un autre groupe.
        commitTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled else { return }
            withAnimation(DS.Motion.panel) {
                item.isDone = target
                item.completedAt = target ? .now : nil
            }
            displayedDone = nil
        }
    }

    private func schedule(dayOffset: Int) {
        let calendar = DS.calendar
        let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: .now)) ?? .now
        setDueDate(calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day))
    }

    private func setDueDate(_ date: Date?) {
        withAnimation(DS.Motion.panel) { item.dueDate = date }
    }

    private func delete() {
        commitTask?.cancel()
        withAnimation(DS.Motion.panel) { modelContext.delete(item) }
    }
}
