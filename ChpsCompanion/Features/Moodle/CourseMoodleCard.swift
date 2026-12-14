import AppKit
import SwiftUI

/// Carte Moodle d'une fiche UE : plan du cours (supports téléchargeables vers les fichiers de l'UE,
/// dépôt des devoirs) et notes détaillées. Sans cours rattaché, propose le rattachement.
struct CourseMoodleCard: View {
    @Environment(MoodleService.self) private var moodle
    let course: Course

    var body: some View {
        if let moodleID = course.moodleCourseID {
            LinkedCourseMoodleCard(course: course, moodleID: moodleID)
        } else {
            DashboardCard(title: "Moodle", subtitle: "Aucun cours Moodle rattaché à \(course.code)") {
                MoodleLinkMenu(course: course)
            } content: {
                Text(moodle.courses.isEmpty
                     ? "Chargement des cours Moodle…"
                     : "Rattache le cours Moodle de cette UE pour retrouver ici ses supports, ses devoirs et tes notes.")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Menu de rattachement (suggestion en tête si un cours Moodle correspond au code ou à l'intitulé).
private struct MoodleLinkMenu: View {
    @Environment(MoodleService.self) private var moodle
    let course: Course

    private var suggestion: MoodleCourse? {
        moodle.courses.first { moodle.suggestedCourse(for: $0, in: [course]) != nil }
    }

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            if let suggestion {
                Button("→ \(suggestion.shortName.isEmpty ? suggestion.fullName : suggestion.shortName)") {
                    moodle.link(suggestion.id, to: course)
                }
                .buttonStyle(.tactile(.secondary, size: .small))
                .help("Rattacher « \(suggestion.fullName) »")
            }
            Menu {
                ForEach(moodle.courses) { item in
                    Button(item.fullName) { moodle.link(item.id, to: course) }
                }
            } label: {
                Text("Rattacher…")
            }
            .menuStyle(.button)
            .buttonStyle(.tactile(.ghost, size: .small))
            .fixedSize()
            .disabled(moodle.courses.isEmpty)
        }
    }
}

private struct LinkedCourseMoodleCard: View {
    @Environment(MoodleService.self) private var moodle
    let course: Course
    let moodleID: Int

    enum Tab: String, CaseIterable, Hashable {
        case contents = "Contenu", grades = "Notes"
    }

    @State private var tab: Tab = .contents
    @State private var sections: [MoodleSection] = []
    @State private var grades: [MoodleGradeLine] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var expanded: Set<String>?

    private var moodleCourse: MoodleCourse? { moodle.course(for: moodleID) }

    var body: some View {
        DashboardCard(title: "Moodle", subtitle: moodleCourse?.fullName ?? "Cours n° \(moodleID)") {
            HStack(spacing: DS.Space.xs) {
                PillPicker(options: Tab.allCases, selection: $tab, size: .small) { Text($0.rawValue) }
                Button {
                    Task { await load(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(IconButtonStyle(diameter: 24))
                .disabled(isLoading)
                .help("Actualiser depuis Moodle")
                Button {
                    NSWorkspace.shared.open(moodleCourse?.viewURL ?? MoodleClient.moodleURL("/course/view.php?id=\(moodleID)"))
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(IconButtonStyle(diameter: 24))
                .help("Ouvrir le cours dans Moodle")
                Menu {
                    Button("Détacher de \(course.code)") { moodle.link(nil, to: course) }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.button)
                .buttonStyle(IconButtonStyle(diameter: 24))
                .menuIndicator(.hidden)
                .fixedSize()
            }
        } content: {
            Group {
                if let loadError, (tab == .contents ? sections.isEmpty : grades.isEmpty) {
                    HStack(spacing: DS.Space.xs) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(DS.Palette.accent)
                        Text(loadError)
                            .font(DS.Typography.body)
                            .foregroundStyle(DS.Palette.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if isLoading && (tab == .contents ? sections.isEmpty : grades.isEmpty) {
                    HStack(spacing: DS.Space.xs) {
                        ProgressView().controlSize(.small)
                        Text("Lecture de Moodle…")
                            .font(DS.Typography.body)
                            .foregroundStyle(DS.Palette.inkTertiary)
                    }
                } else if tab == .contents {
                    contents
                } else {
                    gradeList
                }
            }
            .motion(DS.Motion.panel, value: tab)
        }
        .fixedSize(horizontal: false, vertical: true)
        .task(id: "\(moodleID)-\(tab.rawValue)") { await load(force: false) }
    }

    // MARK: Contenu

    private var visibleSections: [MoodleSection] {
        sections.filter { !$0.modules.isEmpty }
    }

    private var expandedIDs: Set<String> {
        expanded ?? Set(visibleSections.prefix(2).map(\.id))
    }

    @ViewBuilder
    private var contents: some View {
        if visibleSections.isEmpty {
            Text("Ce cours ne contient aucune activité.")
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.inkTertiary)
        } else {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                ForEach(visibleSections) { section in
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        DisclosureHeader(
                            title: section.title.isEmpty ? "Section" : section.title,
                            count: section.modules.count,
                            isExpanded: Binding(
                                get: { expandedIDs.contains(section.id) },
                                set: { isOpen in
                                    var ids = expandedIDs
                                    if isOpen { ids.insert(section.id) } else { ids.remove(section.id) }
                                    expanded = ids
                                }
                            )
                        )
                        .padding(.leading, section.isSubsection ? DS.Space.md : 0)
                        .opacity(section.isVisible ? 1 : 0.6)
                        if expandedIDs.contains(section.id) {
                            VStack(spacing: DS.Space.xxs) {
                                ForEach(section.modules) { module in
                                    MoodleModuleRow(module: module, course: course)
                                }
                            }
                            .padding(.leading, section.isSubsection ? DS.Space.md : 0)
                            .transition(.opacity)
                        }
                    }
                }
            }
            .motion(DS.Motion.panel, value: expandedIDs)
        }
    }

    // MARK: Notes

    @ViewBuilder
    private var gradeList: some View {
        if grades.isEmpty {
            Text("Aucune note affichée par Moodle pour ce cours.")
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.inkTertiary)
        } else {
            VStack(spacing: 0) {
                ForEach(grades) { line in
                    HStack(spacing: DS.Space.sm) {
                        Text(line.name)
                            .font(DS.Typography.body)
                            .foregroundStyle(DS.Palette.ink)
                            .lineLimit(1)
                            .help(line.feedback.map { "\(line.name) — \($0)" } ?? line.name)
                        if line.feedback != nil {
                            Image(systemName: "text.bubble")
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(DS.Palette.inkTertiary)
                                .frame(width: 18)
                                .help(line.feedback ?? "")
                        }
                        Spacer(minLength: DS.Space.xs)
                        Text(line.grade)
                            .font(DS.Typography.code)
                            .monospacedDigit()
                            .foregroundStyle(line.grade == "-" ? DS.Palette.inkTertiary : DS.Palette.ink)
                        Text(line.range.map { "/ \($0)" } ?? "")
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(DS.Palette.inkTertiary)
                            .frame(width: 88, alignment: .leading)
                    }
                    .frame(height: 36)
                    if line.id != grades.last?.id {
                        Divider().overlay(DS.Palette.hairline)
                    }
                }
            }
        }
    }

    // MARK: Chargement

    private func load(force: Bool) async {
        isLoading = true
        defer { isLoading = false }
        do {
            switch tab {
            case .contents:
                sections = try await moodle.contents(of: moodleID, forceRefresh: force)
            case .grades:
                grades = try await moodle.grades(of: moodleID)
            }
            loadError = nil
        } catch is CancellationError {
            return
        } catch {
            loadError = error.localizedDescription
        }
    }
}

/// Activité du cours : supports téléchargeables, devoirs à déposer, liens vers Moodle.
private struct MoodleModuleRow: View {
    @Environment(MoodleService.self) private var moodle
    @Environment(AppRouter.self) private var router
    let module: MoodleModule
    let course: Course
    @State private var isHovered = false

    private var isDownloading: Bool { moodle.downloading.contains(module.id) }
    private var wasDownloaded: Bool { module.url.map { moodle.downloaded.contains($0.absoluteString) } ?? false }

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: module.symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(module.isVisible ? DS.Palette.inkSecondary : DS.Palette.inkTertiary)
                .frame(width: 18)
            Text(module.name)
                .font(module.module == "label" ? DS.Typography.caption : DS.Typography.body)
                .foregroundStyle(module.isVisible && module.module != "label" ? DS.Palette.ink : DS.Palette.inkTertiary)
                .lineLimit(1)
                .help(module.name)
            if module.isCompleted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(DS.Palette.success)
                    .font(.system(size: 11))
                    .help("Terminé")
            }
            Spacer(minLength: DS.Space.xs)

            if isHovered && module.isVisible {
                HStack(spacing: DS.Space.xxs) {
                    if module.isAssignment, let url = module.url {
                        Button {
                            router.submitToMoodle(link: url.absoluteString, title: module.name)
                        } label: {
                            Image(systemName: "tray.and.arrow.up")
                        }
                        .buttonStyle(IconButtonStyle(diameter: 24))
                        .help("Déposer des fichiers sur Moodle…")
                    }
                    if let url = module.url {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Image(systemName: "arrow.up.right.square")
                        }
                        .buttonStyle(IconButtonStyle(diameter: 24))
                        .help("Ouvrir dans Moodle")
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            if module.isDownloadable {
                downloadButton
            } else if module.module != "label" {
                Text(module.isVisible ? module.typeName : "Non accessible")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .frame(width: 88, alignment: .trailing)
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 36)
        .hoverRow(isHovered: $isHovered)
        .contextMenu {
            if module.isDownloadable {
                Button("Télécharger dans \(course.code)") { Task { await moodle.download(module, into: course) } }
            }
            if module.isAssignment, let url = module.url {
                Button("Déposer des fichiers…") { router.submitToMoodle(link: url.absoluteString, title: module.name) }
            }
            if let url = module.url {
                Button("Ouvrir dans Moodle") { NSWorkspace.shared.open(url) }
            }
        }
    }

    private var downloadButton: some View {
        Button {
            Task { await moodle.download(module, into: course) }
        } label: {
            HStack(spacing: DS.Space.xxs) {
                if isDownloading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: wasDownloaded ? "checkmark" : "arrow.down.circle")
                }
                Text(isDownloading ? "Téléchargement…" : (wasDownloaded ? "Téléchargé" : "Télécharger"))
            }
        }
        .buttonStyle(.tactile(wasDownloaded ? .ghost : .secondary, size: .small))
        .disabled(isDownloading)
        .frame(width: 128, alignment: .trailing)
        .help(wasDownloaded
              ? "Déjà téléchargé : un nouveau téléchargement crée une copie"
              : "PDF et images rejoignent les fichiers de \(course.code) ; les autres formats vont dans Téléchargements/URCA")
    }
}
