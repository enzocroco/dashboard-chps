import SwiftUI

/// Palette ⌘K : navigation rapide vers une section, une UE ou une action.
struct CommandPaletteView: View {
    @Environment(AppRouter.self) private var router
    @Environment(VaultService.self) private var vault
    let courses: [Course]

    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var isFocused: Bool
    @Namespace private var highlight

    private struct Item: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let detail: String?
        let isCode: Bool
        let action: @MainActor (AppRouter) -> Void
    }

    private var items: [Item] {
        var all: [Item] = AppSection.allCases.map { section in
            Item(id: "section-\(section.rawValue)", symbol: section.symbol, title: section.title,
                 detail: section.shortcutLabel, isCode: false) { $0.go(section) }
        }
        all += courses.map { course in
            Item(id: "course-\(course.code)", symbol: "circle.fill", title: course.title,
                 detail: course.code, isCode: true) { $0.open(courseCode: course.code, semester: course.semester) }
        }
        all.append(Item(id: "action-new-course", symbol: "plus", title: "Nouvelle UE", detail: "⇧⌘N",
                        isCode: false) { $0.newCourse() })

        let needle = query.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: DS.locale)
        guard !needle.isEmpty else { return all }
        func matches(_ text: String) -> Bool {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: DS.locale).contains(needle)
        }
        let filtered = all.filter { matches("\($0.title) \($0.detail ?? "")") }
        // Notes du Vault : seulement quand on tape quelque chose, pour ne pas noyer la liste.
        let notes = vault.notes
            .filter { matches("\($0.title) \($0.path) \($0.tags.joined(separator: " "))") }
            .prefix(8)
            .map { note in
                Item(id: "note-\(note.path)", symbol: "doc.text", title: note.title, detail: note.folder,
                     isCode: false) { $0.openNote(note.path) }
            }
        return filtered + notes
    }

    var body: some View {
        let results = items

        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: DS.Space.sm) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .frame(width: 18)
                    TextField("Aller à une matière, une note, une section…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .focused($isFocused)
                        .onSubmit { run(results) }
                    Keycap(text: "esc")
                }
                .padding(.horizontal, DS.Space.md)
                .frame(height: 48)

                Divider().overlay(DS.Palette.hairline)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: DS.Space.xxs) {
                            if results.isEmpty {
                                Text("Aucun résultat pour « \(query) »")
                                    .font(DS.Typography.body)
                                    .foregroundStyle(DS.Palette.inkTertiary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(DS.Space.sm)
                            }
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                row(item, isHighlighted: index == highlighted)
                                    .id(index)
                                    .onTapGesture {
                                        highlighted = index
                                        run(results)
                                    }
                                    .onHover { if $0 { highlighted = index } }
                            }
                        }
                        .padding(DS.Space.xs)
                    }
                    .frame(maxHeight: 360)
                    .onChange(of: highlighted) { _, value in
                        withAnimation(DS.Motion.micro) { proxy.scrollTo(value) }
                    }
                }
            }
            .frame(width: 560)
            .fixedSize(horizontal: false, vertical: true)
            .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(DS.Palette.strokeStrong, lineWidth: DS.Stroke.hairline)
            )
            .floatingShadow()
            .padding(DS.Space.md)
            Spacer(minLength: 0)
        }
        .task {
            // Le panneau doit être clé avant de pouvoir donner le focus au champ.
            try? await Task.sleep(for: .milliseconds(30))
            isFocused = true
        }
        .onChange(of: query) { highlighted = 0 }
        .onKeyPress(.downArrow) {
            highlighted = min(highlighted + 1, max(results.count - 1, 0))
            return .handled
        }
        .onKeyPress(.upArrow) {
            highlighted = max(highlighted - 1, 0)
            return .handled
        }
        .onKeyPress(.escape) {
            close()
            return .handled
        }
        .motion(DS.Motion.micro, value: highlighted)
    }

    private func row(_ item: Item, isHighlighted: Bool) -> some View {
        HStack(spacing: DS.Space.sm) {
            Group {
                if item.isCode, let course = courses.first(where: { "course-\($0.code)" == item.id }) {
                    Circle().fill(course.tint.color).frame(width: 8, height: 8)
                } else {
                    Image(systemName: item.symbol)
                        .symbolRenderingMode(.hierarchical)
                }
            }
            .frame(width: 18)
            Text(item.title)
                .font(DS.Typography.body)
                .lineLimit(1)
            Spacer()
            if let detail = item.detail {
                Text(detail)
                    .font(item.isCode ? DS.Typography.codeSmall : DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
        }
        .foregroundStyle(DS.Palette.ink)
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 36)
        .background {
            if isHighlighted {
                RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                    .fill(DS.Palette.surfaceRaised)
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                            .strokeBorder(DS.Palette.hairline, lineWidth: DS.Stroke.hairline)
                    )
                    .matchedGeometryEffect(id: "highlight", in: highlight)
            }
        }
        .contentShape(Rectangle())
    }

    private func run(_ results: [Item]) {
        guard results.indices.contains(highlighted) else { return }
        let action = results[highlighted].action
        close()
        action(router)
    }

    private func close() {
        router.isCommandPalettePresented = false
        query = ""
    }
}
