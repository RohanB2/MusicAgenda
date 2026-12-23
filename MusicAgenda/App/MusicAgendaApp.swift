import SwiftData
import SwiftUI

@main
struct MusicAgendaApp: App {
    @State private var app = AppState()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        #if os(macOS)
        Window("Music Agenda", id: "main") { root.frame(minWidth: 760, minHeight: 520) }
            .defaultSize(width: 1120, height: 760)
            .commands { AppCommands(router: app.router) }
        Settings {
            if let ready = app.ready { SettingsView().frame(width: 480, height: 460).modifier(ready) }
        }
        #else
        WindowGroup { root }
        #endif
    }

    @ViewBuilder private var root: some View {
        if let ready = app.ready {
            ContentView()
                .environment(app.router)
                .environment(app.search)
                .modifier(ready)
                .onOpenURL { app.router.open($0, library: ready.library) }
                .onChange(of: scenePhase, initial: true) { _, phase in app.scenePhaseChanged(phase) }
        } else {
            LibraryProblemView(message: app.failure ?? "") { app.load() }
        }
    }
}

/// Everything that lives as long as the app does.
@Observable
final class AppState {
    /// The opened library and its services, passed to every window.
    struct Ready: ViewModifier {
        let library: Library
        let sync: SyncService

        func body(content: Content) -> some View {
            content
                .environment(library)
                .environment(sync)
                .modelContainer(library.container)
        }
    }

    let router = Router()
    let search = SearchModel()
    private(set) var ready: Ready?
    private(set) var failure: String?

    init() {
        load()
        observeWidget()
    }

    func load() {
        do {
            let library = Library(container: try LibraryStore.makeContainer())
            let sync = SyncService(library: library)
            ready = Ready(library: library, sync: sync)
            failure = nil
            guard !LibraryStore.isRunningTests else { return }
            // Covers for albums added before artwork was kept on disk.
            for album in (try? library.context.fetch(FetchDescriptor<Album>())) ?? [] { library.keepArtwork(for: album) }
            #if os(macOS)
            sync.start()
            #endif
        } catch {
            failure = error.localizedDescription
        }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        guard let ready, !LibraryStore.isRunningTests else { return }
        if phase == .active { ready.library.refreshFromDisk() }
        #if os(iOS)
        // iOS suspends the network in the background, so reconnect on return.
        if phase == .active { ready.sync.start() }
        if phase == .background { ready.sync.stop() }
        #endif
    }

    /// The widget runs in another process and announces its changes system-wide.
    private func observeWidget() {
        let relay = Notification.Name(LibraryStore.externalChangeName)
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, name, _, _ in
            if let name { NotificationCenter.default.post(name: Notification.Name(name.rawValue as String), object: nil) }
        }, LibraryStore.externalChangeName as CFString, nil, .deliverImmediately)
        NotificationCenter.default.addObserver(forName: relay, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.ready?.library.refreshFromDisk()
                self?.ready?.library.onLocalChange?() // Pass it on to the other device.
            }
        }
    }
}

/// Shown instead of crashing when the library can't be opened.
private struct LibraryProblemView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Your Library Couldn't Be Opened", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text("Nothing has been deleted. \(message)")
        } actions: {
            Button("Try Again", action: retry).buttonStyle(.borderedProminent)
            #if os(macOS)
            if let folder = LibraryStore.containerURL { Button("Show in Finder") { NSWorkspace.shared.open(folder) } }
            #endif
        }
    }
}

#if os(macOS)
struct AppCommands: Commands {
    let router: Router

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}
        CommandGroup(after: .textEditing) {
            Button("Search Apple Music") {
                router.show(.search)
                router[.search] = []
                router.focusSearch += 1
            }
            .keyboardShortcut("f")
        }
        CommandMenu("Go") {
            Button("Home") { router.show(.home) }.keyboardShortcut("1")
            Button("Search") { router.show(.search) }.keyboardShortcut("2")
            Button("Agenda") { router.show(.library(.agenda)) }.keyboardShortcut("3")
            Button("In Progress") { router.show(.library(.inProgress)) }.keyboardShortcut("4")
            Button("Completed") { router.show(.library(.completed)) }.keyboardShortcut("5")
            Divider()
            Button("Back") { if !router[router.section].isEmpty { router[router.section].removeLast() } }
                .keyboardShortcut("[")
                .disabled(router[router.section].isEmpty)
        }
    }
}
#endif
