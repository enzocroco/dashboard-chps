import SwiftData
import SwiftUI

/// État local du panneau To-Do d'une matière.
@MainActor
@Observable
final class CourseTodoModel {
    enum Filter: String, CaseIterable, Hashable {
        case all = "Toutes", open = "À faire", done = "Terminées"
    }

    var draft = ""
    var filter: Filter = .open
    var showUnplanned = true
    var showPlanned = true
    var showDone = false

    func add(to course: Course, context: ModelContext) {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let item = TodoItem(title: title)
        context.insert(item)
        item.course = course
        draft = ""
        if filter == .done { filter = .open }
    }
}

struct CourseTodoPanel: View {
    @Environment(\.modelContext) private var modelContext
    let course: Course

    @State private var model = CourseTodoModel()
    @FocusState private var isInputFocused: Bool

    private var unplanned: [TodoItem] {
        course.todos.filter { !$0.isDone && $0.dueDate == nil }.sorted { $0.createdAt < $1.createdAt }
    }

    private var planned: [TodoItem] {
        course.todos.filter { !$0.isDone && $0.dueDate != nil }
            .sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    }

    private var done: [TodoItem] {
        course.todos.filter(\.isDone)
            .sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
    }

    var body: some View {
        @Bindable var model = model

        DashboardCard(title: "À faire", subtitle: "\(course.openTodos.count) ouvertes · \(done.count) terminées") {
            PillPicker(options: CourseTodoModel.Filter.allCases, selection: $model.filter, size: .small) {
                Text($0.rawValue)
            }
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.md) {
                inputField

                if course.todos.isEmpty {
                    emptyState
                } else {
                    VStack(alignment: .leading, spacing: DS.Space.sm) {
                        if model.filter != .done {
                            group("Non planifiées", items: unplanned, isExpanded: $model.showUnplanned)
                            group("Planifiées", items: planned, isExpanded: $model.showPlanned)
                        }
                        if model.filter != .open {
                            group("Terminées", items: done,
                                  isExpanded: model.filter == .done ? .constant(true) : $model.showDone)
                        }
                    }
                }
            }
            .motion(DS.Motion.panel, value: model.filter)
            .motion(DS.Motion.panel, value: course.todos.map(\.isDone))
            .motion(DS.Motion.panel, value: course.todos.count)
        }
    }

    private var inputField: some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isInputFocused ? DS.Palette.ink : DS.Palette.inkTertiary)
                .frame(width: 18)
            TextField("Ajouter une tâche", text: $model.draft)
                .textFieldStyle(.plain)
                .font(DS.Typography.body)
                .focused($isInputFocused)
                .onSubmit { model.add(to: course, context: modelContext) }
            if !model.draft.isEmpty || isInputFocused {
                HStack(spacing: DS.Space.xxs) {
                    Keycap(text: "↵")
                    Text("pour enregistrer")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 40)
        .cardSurface(radius: DS.Radius.field,
                     fill: DS.Palette.surfaceRaised,
                     stroke: isInputFocused ? DS.Palette.strokeStrong : DS.Palette.hairline)
        .motion(DS.Motion.micro, value: isInputFocused)
    }

    @ViewBuilder
    private func group(_ title: String, items: [TodoItem], isExpanded: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            DisclosureHeader(title: title, count: items.count, isExpanded: isExpanded)
            if isExpanded.wrappedValue {
                ForEach(items) { item in
                    TodoRow(item: item)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)),
                                                removal: .opacity))
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text("Aucune tâche pour cette matière")
                .font(DS.Typography.bodyEmphasis)
                .foregroundStyle(DS.Palette.ink)
            Text("Révisions, exercices, préparation de TP : tape une tâche ci-dessus puis ↵. Les tâches sans date restent hachurées jusqu'à ce que tu les planifies.")
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.inkSecondary)
        }
        .padding(.vertical, DS.Space.xs)
    }
}
