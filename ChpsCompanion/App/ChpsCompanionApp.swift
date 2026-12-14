import SwiftData
import SwiftUI

@main
struct ChpsCompanionApp: App {
    @State private var router = AppRouter()
    @State private var sync: CalendarSyncEngine
    @State private var vault: VaultService
    @State private var files: FileLibrary
    @State private var moodle: MoodleService
    @State private var mail = MailService()
    @State private var grades = GradesService()
    private let container: ModelContainer

    init() {
        #if DEBUG
        MailSelfTest.runIfRequested()
        #endif
        // Conteneur unique pour tout le processus : si SwiftUI recrée la structure `App`, on ne doit
        // jamais ouvrir une seconde base (en démo, ce serait une base en mémoire vide pour les vues).
        let container = ChpsCompanionApp.sharedContainer
        self.container = container
        let vault = VaultService()
        _vault = State(initialValue: vault)
        let sync = CalendarSyncEngine(context: container.mainContext)
        _sync = State(initialValue: sync)
        let files = FileLibrary(context: container.mainContext, vault: vault)
        _files = State(initialValue: files)
        _moodle = State(initialValue: MoodleService(context: container.mainContext, sync: sync, library: files))
        #if DEBUG
        // Options de lancement pour les captures : `--section=calendar`, `--course=CHPS-701`, `--palette`.
        // Le routeur est construit ici puis confié à `State(initialValue:)` : modifier `_router.wrappedValue`
        // dans `init` n'aurait aucun effet (la valeur de `@State` est créée à l'installation de la vue).
        let arguments = CommandLine.arguments
        let launchRouter = AppRouter()
        if let argument = arguments.first(where: { $0.hasPrefix("--section=") }),
           let section = AppSection(rawValue: String(argument.dropFirst("--section=".count))) {
            launchRouter.section = section
        }
        if let argument = arguments.first(where: { $0.hasPrefix("--course=") }) {
            launchRouter.section = .courses
            launchRouter.openCourseCode = String(argument.dropFirst("--course=".count))
        }
        launchRouter.isCommandPalettePresented = arguments.contains("--palette")
        _router = State(initialValue: launchRouter)
        #endif
    }

    var body: some Scene {
        WindowGroup("Master CHPS") {
            RootView()
                .environment(router)
                .environment(sync)
                .environment(vault)
                .environment(files)
                .environment(moodle)
                .environment(mail)
                .environment(grades)
                .environment(\.locale, DS.locale)
                .tint(DS.Palette.accent)
                .frame(minWidth: 1120, minHeight: 720)
        }
        .modelContainer(container)
        .defaultSize(width: 1360, height: 880)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            AppCommands(router: router)
        }

        Settings {
            SettingsView()
                .environment(sync)
                .environment(vault)
                .environment(files)
                .environment(moodle)
                .environment(\.locale, DS.locale)
                .tint(DS.Palette.accent)
        }
        .modelContainer(container)
    }
}

extension ChpsCompanionApp {
    @MainActor static let sharedContainer = makeContainer()

    @MainActor
    static func makeContainer() -> ModelContainer {
        let schema = Schema(ModelSchema.models)
        do {
            return try ModelContainer(for: schema)
        } catch {
            fatalError("Base SwiftData impossible à ouvrir : \(error)")
        }
    }
}

struct AppCommands: Commands {
    let router: AppRouter

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Nouveau devoir…") { router.newAssignment() }
                .keyboardShortcut("n", modifiers: .command)
            Button("Nouvelle UE…") { router.newCourse() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandMenu("Aller") {
            ForEach(AppSection.allCases) { section in
                Button(section.title) { router.go(section) }
                    .keyboardShortcut(section.shortcut, modifiers: .command)
            }
            Divider()
            Button("Palette de commandes") { router.toggleCommandPalette() }
                .keyboardShortcut("k", modifiers: .command)
        }
    }
}
