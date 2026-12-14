import AppKit
import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSyncEngine.self) private var sync
    @Environment(VaultService.self) private var vault
    @Environment(FileLibrary.self) private var files
    @Environment(MoodleService.self) private var moodle
    @Environment(MailService.self) private var mail
    @Environment(GradesService.self) private var grades
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Course.code) private var courses: [Course]
    @State private var palette = CommandPalettePanelController()
    @State private var hostWindow: NSWindow?

    var body: some View {
        @Bindable var router = router

        NavigationSplitView {
            SidebarView(courses: courses)
                .navigationSplitViewColumnWidth(min: 240, ideal: 264, max: 320)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DS.Palette.canvas.ignoresSafeArea())
                .toolbarBackground(.hidden, for: .windowToolbar)
        }
        .background(WindowAccessor { hostWindow = $0 })
        .onChange(of: router.isCommandPalettePresented) { updatePalette() }
        .onChange(of: hostWindow) { updatePalette() }
        .onAppear { updatePalette() }
        .sheet(item: $router.courseEditor) { request in
            CourseEditorSheet(course: request.courseCode.flatMap { code in courses.first { $0.code == code } },
                              existingCodes: Set(courses.map(\.code)))
        }
        .sheet(item: $router.assignmentEditor) { request in
            AssignmentEditorSheet(
                assignment: request.assignmentID.flatMap { modelContext.model(for: $0) as? Assignment },
                preselectedCourseCode: request.courseCode
            )
        }
        .sheet(item: $router.noteEditor) { request in
            NoteEditorSheet(path: request.path, startEditing: request.startEditing)
        }
        .sheet(item: $router.pdfViewer) { request in
            PDFViewerSheet(request: request)
        }
        .sheet(item: $router.moodleSubmission) { request in
            MoodleSubmissionSheet(request: request)
        }
        .task { await sync.runPeriodically() }
        .task { await moodle.runPeriodically() }
        .task { await mail.runPeriodically() }
        .task { await grades.runPeriodically() }
        .task(id: moodle.username) { await mail.syncCredentials() }
        .task {
            await vault.restore()
            await files.reconcile()
        }
        .onChange(of: vault.revision) {
            Task { await files.reconcile() }
        }
    }

    /// La palette vit dans un panneau flottant : un `.overlay` passerait sous les colonnes AppKit
    /// de `NavigationSplitView` et resterait invisible tout en captant le clavier.
    private func updatePalette() {
        if router.isCommandPalettePresented {
            guard !palette.isVisible else { return }
            palette.show(over: hostWindow, router: router) {
                CommandPaletteView(courses: courses)
                    .environment(router)
                    .environment(vault)
                    .environment(\.locale, DS.locale)
                        .tint(DS.Palette.accent)
            }
        } else {
            palette.hide()
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch router.section {
        case .dashboard, .courses:
            if courses.isEmpty {
                OnboardingEmptyState(onAdd: { router.newCourse() })
            } else if router.section == .dashboard {
                DashboardView(courses: courses)
            } else {
                CoursesSection(courses: courses)
            }
        case .assignments:
            AssignmentsView()
        case .calendar:
            CalendarView()
        case .library:
            LibraryView()
        case .moodle:
            MoodleView()
        case .mail:
            MailView()
        case .grades:
            GradesView()
        }
    }
}

// MARK: - États vides

struct OnboardingEmptyState: View {
    let onAdd: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label {
                Text("Aucune matière pour l'instant")
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Palette.ink)
            } icon: {
                Image(systemName: "books.vertical")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
        } description: {
            Text("Ajoute tes UE pour construire ton tableau de bord : échéances, tâches par matière et progression du semestre.")
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.inkSecondary)
                .frame(maxWidth: 400)
        } actions: {
            Button(action: onAdd) {
                Label("Ajouter une UE", systemImage: "plus")
            }
            .buttonStyle(.tactile(.primary))
            .keyboardShortcut(.defaultAction)
        }
    }
}
