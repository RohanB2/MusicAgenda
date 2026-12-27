import SwiftData
import SwiftUI

enum LibrarySort: String, CaseIterable, Identifiable {
    case upNext = "Up Next", recent = "Recent Activity", added = "Date Added", title = "Title"
    case artist = "Artist", released = "Release Date", rating = "Rating", length = "Length"
    var id: Self { self }

    static func options(for status: AlbumStatus) -> [LibrarySort] {
        switch status {
        case .agenda: [.upNext, .added, .title, .artist, .released, .length]
        case .inProgress: [.recent, .added, .title, .artist, .released, .length]
        case .completed: [.recent, .rating, .added, .title, .artist, .released, .length]
        }
    }

    func sort(_ albums: [Album]) -> [Album] {
        func by<T: Comparable>(_ key: (Album) -> T, descending: Bool = false) -> [Album] {
            albums.map { ($0, key($0)) }.sorted {
                if $0.1 != $1.1 { return descending ? $0.1 > $1.1 : $0.1 < $1.1 }
                return $0.0.title.localizedStandardCompare($1.0.title) == .orderedAscending
            }.map(\.0)
        }
        switch self {
        case .upNext:
            // Ordered albums first, then anything added since, newest first.
            return albums.sorted {
                let (a, b) = ($0.queuePosition ?? .infinity, $1.queuePosition ?? .infinity)
                return a != b ? a < b : $0.dateAdded > $1.dateAdded
            }
        case .recent: return by(\.lastActivity, descending: true)
        case .added: return by(\.dateAdded, descending: true)
        case .title: return by { $0.title.lowercased() }
        case .artist: return by { $0.artist.lowercased() }
        case .released: return by({ $0.releaseDateString ?? "" }, descending: true)
        case .rating: return by({ $0.rating ?? 0 }, descending: true)
        case .length: return by(\.durationMillis)
        }
    }
}

struct LibraryView: View {
    let status: AlbumStatus

    @Environment(Library.self) private var library
    @Environment(Router.self) private var router
    @Query private var albums: [Album]
    @State private var searchText = ""
    @State private var reviewAlbum: Album?
    @State private var albumToRemove: Album?
    #if os(macOS)
    @AppStorage("libraryUsesGrid") private var usesGrid = true
    #else
    @AppStorage("libraryUsesGrid") private var usesGrid = false
    #endif
    @AppStorage private var sort: LibrarySort

    init(status: AlbumStatus) {
        self.status = status
        _sort = AppStorage(wrappedValue: LibrarySort.options(for: status)[0], "sort.\(status.rawValue)")
    }

    private var canReorder: Bool { status == .agenda && sort == .upNext && searchText.isEmpty }

    private var shown: [Album] {
        let words = SearchText.tokens(searchText)
        let matching = albums.filter { album in
            guard album.status == status else { return false }
            let haystack = SearchText.tokens("\(album.title) \(album.artist) \(album.genre ?? "")")
            return words.allSatisfy { word in haystack.contains { $0.hasPrefix(word) } }
        }
        return sort.sort(matching)
    }

    var body: some View {
        let shown = shown
        Group {
            if shown.isEmpty {
                emptyState
            } else if usesGrid {
                grid(shown)
            } else {
                list(shown)
            }
        }
        .navigationTitle(status.title)
        .searchable(text: $searchText, prompt: "Filter \(status.title)")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Sort By", selection: $sort) {
                        ForEach(LibrarySort.options(for: status)) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                    Picker("View As", selection: $usesGrid) {
                        Label("Grid", systemImage: "square.grid.2x2").tag(true)
                        Label("List", systemImage: "list.bullet").tag(false)
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Sort and View", systemImage: "line.3.horizontal.decrease.circle")
                }
            }
        }
        .sheet(item: $reviewAlbum) { RatingSheetView(album: $0) }
        .confirmRemoval(of: $albumToRemove, library: library)
    }

    private func grid(_ shown: [Album]) -> some View {
        ScrollView {
            LazyVGrid(columns: Layout.cardColumns, spacing: 22) {
                ForEach(shown) { album in
                    let card = Button { router.push(.saved(album)) } label: { SavedAlbumCard(album: album) }
                        .buttonStyle(.plain)
                        .contextMenu { menu(album) }
                    if canReorder {
                        card.draggable(album.id)
                            .dropDestination(for: String.self) { ids, _ in move(ids.first, before: album, in: shown) }
                    } else {
                        card
                    }
                }
            }
            .padding(Layout.margin)
        }
    }

    private func list(_ shown: [Album]) -> some View {
        List {
            ForEach(shown) { album in
                Button { router.push(.saved(album)) } label: { SavedAlbumRow(album: album) }
                    .buttonStyle(.plain)
                    .contextMenu { menu(album) }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Remove", systemImage: "trash") { albumToRemove = album }.tint(.red)
                    }
                    .swipeActions(edge: .leading) {
                        if status == .completed {
                            Button("Review", systemImage: "star") { reviewAlbum = album }.tint(.yellow)
                        } else {
                            Button("Listened", systemImage: "checkmark") { library.setAllListened(true, for: album) }.tint(.green)
                        }
                    }
            }
            .onMove(perform: canReorder ? { source, destination in
                var order = shown
                order.move(fromOffsets: source, toOffset: destination)
                library.setQueue(order)
            } : nil)
        }
        #if os(iOS)
        .listStyle(.plain)
        #endif
    }

    private func menu(_ album: Album) -> some View {
        SavedAlbumMenu(album: album, onReview: { reviewAlbum = album }, onRemove: { albumToRemove = album })
    }

    @discardableResult
    private func move(_ id: String?, before target: Album, in shown: [Album]) -> Bool {
        guard let from = shown.firstIndex(where: { $0.id == id }), let to = shown.firstIndex(where: { $0.id == target.id }), from != to else { return false }
        var order = shown
        order.move(fromOffsets: [from], toOffset: from < to ? to + 1 : to)
        withAnimation { library.setQueue(order) }
        return true
    }

    @ViewBuilder private var emptyState: some View {
        if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            ContentUnavailableView {
                Label(emptyTitle, systemImage: status.icon)
            } description: {
                Text(emptyMessage)
            } actions: {
                if status == .agenda { Button("Find Albums") { router.show(.search) }.buttonStyle(.borderedProminent) }
            }
        }
    }

    private var emptyTitle: String {
        switch status {
        case .agenda: "Your Agenda Is Empty"
        case .inProgress: "Nothing in Progress"
        case .completed: "No Completed Albums"
        }
    }

    private var emptyMessage: String {
        switch status {
        case .agenda: "Albums you want to hear go here."
        case .inProgress: "Check off a track and its album moves here."
        case .completed: "Albums land here once every track is checked off."
        }
    }
}
