import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(Library.self) private var library

    var body: some View {
        #if os(macOS)
        let layout = MacLayout()
        #else
        let layout = PhoneLayout()
        #endif
        layout.alert("Something Went Wrong", isPresented: Binding(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })) {
        } message: {
            Text(library.problem ?? "")
        }
    }
}

/// The first page of a section, plus everything that can be opened from it.
private struct SectionStack<Root: View>: View {
    let section: AppSection
    @ViewBuilder var root: Root
    @Environment(Router.self) private var router

    var body: some View {
        NavigationStack(path: Binding(get: { router[section] }, set: { router[section] = $0 })) {
            root.navigationDestination(for: Route.self) { route in
                Group {
                    switch route {
                    case .album(let id, let catalog, let highlight): AlbumPage(id: id, catalog: catalog, highlight: highlight)
                    case .artist(let id, let name): ArtistDetailView(artistId: id, artistName: name)
                    case .genre(let genre): GenreView(genre: genre)
                    case .likedTracks: LikedTracksView()
                    case .listeningTime: TimeListenedDetailView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // macOS draws the previous page again whenever its data changes, so an opened page must be opaque.
                .background { Color.page.ignoresSafeArea() }
            }
        }
    }
}

#if os(macOS)
private struct MacLayout: View {
    @Environment(Router.self) private var router
    @Environment(SearchModel.self) private var search
    @Query private var albums: [Album]

    var body: some View {
        let counts = Dictionary(grouping: albums, by: \.status).mapValues(\.count)
        NavigationSplitView {
            List(selection: Binding<AppSection?>(get: { router.section }, set: { if let new = $0 { router.section = new } })) {
                Section("Discover") {
                    Label("Home", systemImage: "house.fill").tag(AppSection.home)
                    Label("Search", systemImage: "magnifyingglass").tag(AppSection.search)
                }
                Section("Library") {
                    ForEach(AlbumStatus.allCases) { status in
                        Label(status.title, systemImage: status.icon).badge(counts[status] ?? 0).tag(AppSection.library(status))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            SectionStack(section: router.section) {
                switch router.section {
                case .home: HomeDashboardView()
                case .search: SearchView(model: search)
                case .library(let status): LibraryView(status: status)
                }
            }
            .id(router.section)
        }
    }
}
#else
private struct PhoneLayout: View {
    @Environment(Router.self) private var router
    @Environment(SearchModel.self) private var search
    @State private var status = AlbumStatus.agenda
    @State private var showSettings = false

    private enum Tab: Hashable { case home, search, library }

    private var tab: Binding<Tab> {
        Binding {
            switch router.section {
            case .home: .home
            case .search: .search
            case .library: .library
            }
        } set: { new in
            switch new {
            // Tapping the current tab again returns to its first page, as elsewhere on iPhone.
            case .home: if router.section == .home { router[.home] = [] }; router.section = .home
            case .search: if router.section == .search { router[.search] = [] }; router.section = .search
            case .library:
                if case .library = router.section { router[router.section] = [] }
                router.section = .library(status)
            }
        }
    }

    var body: some View {
        TabView(selection: tab) {
            SwiftUI.Tab("Home", systemImage: "house.fill", value: Tab.home) {
                SectionStack(section: .home) {
                    HomeDashboardView().toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Settings", systemImage: "gearshape") { showSettings = true }
                        }
                    }
                }
            }
            SwiftUI.Tab("Search", systemImage: "magnifyingglass", value: Tab.search) {
                SectionStack(section: .search) { SearchView(model: search) }
            }
            SwiftUI.Tab("Library", systemImage: "square.stack.fill", value: Tab.library) {
                SectionStack(section: .library(status)) {
                    LibraryView(status: status)
                        .id(status)
                        .navigationBarTitleDisplayMode(.inline)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            Picker("Show", selection: $status) {
                                ForEach(AlbumStatus.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .padding(.horizontal, Layout.margin).padding(.vertical, 8)
                            .background(.bar)
                        }
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
            }
        }
        .onChange(of: router.section) { _, section in
            if case .library(let new) = section { status = new }
        }
        .onChange(of: status) { _, new in
            if case .library = router.section { router.section = .library(new) }
        }
    }
}
#endif
