import SwiftData
import SwiftUI

struct SearchView: View {
    @Bindable var model: SearchModel
    @Environment(Router.self) private var router
    @Query private var saved: [Album]
    @State private var filter = Filter.all
    @State private var isSearchPresented = false

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", albums = "Albums", songs = "Songs", singles = "Singles & EPs", artists = "Artists"
        var id: Self { self }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                switch model.phase {
                case .idle:
                    BrowseView(model: model)
                case .failed(let error):
                    CatalogErrorView(error: error) { model.submit() }.padding(.top, 60)
                case .searching where model.results.isEmpty:
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 100)
                case .searching, .done:
                    if model.results.isEmpty {
                        ContentUnavailableView.search(text: model.searchedQuery).padding(.top, 60)
                    } else {
                        // Old results stay, dimmed, while the next ones load. No flashing between keystrokes.
                        results.opacity(model.phase == .searching ? 0.5 : 1)
                    }
                }
            }
            .padding(Layout.margin)
            .animation(.easeOut(duration: 0.15), value: model.phase)
        }
        #if os(iOS)
        .scrollDismissesKeyboard(.immediately)
        #endif
        .navigationTitle("Search")
        .searchable(text: $model.text, isPresented: $isSearchPresented, prompt: "Albums, artists or songs")
        .autocorrectionDisabled()
        #if os(iOS)
        .textInputAutocapitalization(.never)
        #endif
        .onSubmit(of: .search) { model.submit() }
        .onChange(of: router.focusSearch, initial: true) { _, count in if count > 0 { isSearchPresented = true } }
    }

    // MARK: Results

    private var available: [Filter] {
        let results = model.results
        return Filter.allCases.filter {
            switch $0 {
            case .all: true
            case .albums: !results.albums.isEmpty
            case .songs: !results.songs.isEmpty
            case .singles: !results.singles.isEmpty
            case .artists: !results.artists.isEmpty
            }
        }
    }

    @ViewBuilder private var results: some View {
        let savedIds = Set(saved.map(\.id))
        let results = model.results
        let filter = available.contains(filter) ? filter : .all

        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(available) { option in
                    Button(option.rawValue) { self.filter = option }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(option == filter ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: .capsule)
                        .foregroundStyle(option == filter ? .white : .primary)
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(option == filter ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)

        switch filter {
        case .all:
            if let top = results.top {
                VStack(alignment: .leading, spacing: 14) {
                    SectionHeader("Top Result")
                    TopResultCard(hit: top.leading(withSaved: savedIds), savedIds: savedIds, onOpen: model.rememberCurrent)
                }
            }
            albumGrid("Albums", results.albums, limit: 12, more: .albums, savedIds)
            songList(results.songs, limit: 6)
            albumGrid("Singles & EPs", results.singles, limit: 6, more: .singles, savedIds)
            artistShelf(results.artists)
        case .albums: albumGrid("Albums", results.albums, limit: nil, more: .albums, savedIds)
        case .singles: albumGrid("Singles & EPs", results.singles, limit: nil, more: .singles, savedIds)
        case .songs: songList(results.songs, limit: nil)
        case .artists: artistShelf(results.artists)
        }
    }

    @ViewBuilder
    private func albumGrid(_ title: String, _ hits: [AlbumHit], limit: Int?, more: Filter, _ savedIds: Set<String>) -> some View {
        if !hits.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: title) {
                    if let limit, hits.count > limit { Button("Show All") { filter = more }.buttonStyle(.borderless) }
                }
                LazyVGrid(columns: Layout.cardColumns, spacing: 22) {
                    ForEach(hits.prefix(limit ?? hits.count).map { $0.leading(withSaved: savedIds) }) { hit in
                        CatalogAlbumCard(album: hit.album, editions: hit.editions,
                                         isSaved: savedIds.contains(String(hit.id)), onOpen: model.rememberCurrent)
                    }
                }
            }
        }
    }

    @ViewBuilder private func songList(_ songs: [SongHit], limit: Int?) -> some View {
        if !songs.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "Songs") {
                    if let limit, songs.count > limit { Button("Show All") { filter = .songs }.buttonStyle(.borderless) }
                }
                LazyVStack(spacing: 0) {
                    let shown = Array(songs.prefix(limit ?? songs.count))
                    ForEach(shown) { hit in
                        Button {
                            model.rememberCurrent()
                            if let album = hit.song.parentAlbum { router.push(.catalog(album, highlight: hit.song.trackId)) }
                        } label: {
                            SongRow(song: hit.song)
                        }
                        .buttonStyle(.plain)
                        if hit.id != shown.last?.id { Divider().padding(.leading, 68) }
                    }
                }
                .panel()
            }
        }
    }

    @ViewBuilder private func artistShelf(_ artists: [ArtistHit]) -> some View {
        if !artists.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Artists")
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(artists) { artist in
                            Button {
                                model.rememberCurrent()
                                router.push(.artist(id: artist.id, name: artist.name))
                            } label: {
                                VStack(spacing: 8) {
                                    ArtworkView(url: artist.artworkUrl, size: ArtworkSize.small, maxPixels: 220, cornerRadius: 50).frame(width: 100)
                                    Text(artist.name).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
                                }
                                .frame(width: 110)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }
}

private struct SongRow: View {
    let song: ITunesResult

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: song.artworkUrl100, size: ArtworkSize.small, maxPixels: 120, cornerRadius: 5).frame(width: 42)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(song.trackName ?? "").fontWeight(.medium).lineLimit(1)
                    if song.trackExplicitness == "explicit" { ExplicitBadge() }
                }
                Text("\(song.artistName ?? "") · \(song.parentAlbum?.displayTitle ?? "")").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Format.trackLength(song.trackTimeMillis)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .contentShape(.rect)
    }
}

private struct TopResultCard: View {
    let hit: TopHit
    let savedIds: Set<String>
    let onOpen: () -> Void
    @Environment(Router.self) private var router

    var body: some View {
        HStack(spacing: 18) {
            Button(action: open) {
                HStack(spacing: 18) {
                    switch hit {
                    case .artist(let artist):
                        ArtworkView(url: artist.artworkUrl, maxPixels: 300, cornerRadius: 60).frame(width: 110)
                        text(artist.name, "Artist", isExplicit: false)
                    case .album(let album):
                        ArtworkView(url: album.album.artworkUrl100, maxPixels: 300).frame(width: 110)
                        text(album.album.displayTitle,
                             [album.album.artistName, Format.year(album.album.releaseDate)].compactMap { $0 }.joined(separator: " · "),
                             isExplicit: album.album.isExplicit)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if case .album(let album) = hit { QuickAddButton(album: album.album, isSaved: savedIds.contains(String(album.id))) }
        }
        .padding(16)
        .frame(maxWidth: 560)
        .panel()
    }

    private func text(_ title: String, _ subtitle: String, isExplicit: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title).font(.title2.bold()).lineLimit(2).multilineTextAlignment(.leading)
                if isExplicit { ExplicitBadge() }
            }
            Text(subtitle).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
        }
    }

    private func open() {
        onOpen()
        switch hit {
        case .artist(let artist): router.push(.artist(id: artist.id, name: artist.name))
        case .album(let album): router.push(.catalog(album.album))
        }
    }
}

// MARK: - Before searching

private struct BrowseView: View {
    let model: SearchModel
    @Environment(Router.self) private var router
    @Query private var saved: [Album]
    @State private var chart: [ITunesResult] = []

    var body: some View {
        if !model.recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Recent Searches") { Button("Clear") { model.clearRecent() }.buttonStyle(.borderless) }
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(model.recent, id: \.self) { query in
                            Button {
                                model.text = query
                                model.submit()
                            } label: {
                                Label(query, systemImage: "clock").font(.subheadline).padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(.quaternary, in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }

        // If the chart can't load, browsing by genre still works and shows its own error.
        if !chart.isEmpty {
            let savedIds = Set(saved.map(\.id))
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Popular Right Now")
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(chart, id: \.collectionId) { album in
                            CatalogAlbumCard(album: album, isSaved: savedIds.contains(String(album.collectionId ?? 0))).frame(width: 160)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }

        VStack(alignment: .leading, spacing: 14) {
            SectionHeader("Browse by Genre")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                ForEach(Genre.all) { genre in
                    Button { router.push(.genre(genre)) } label: {
                        Text(genre.title).font(.title3.bold()).foregroundStyle(.white)
                            .padding(14)
                            .frame(maxWidth: .infinity, minHeight: 88, alignment: .bottomLeading)
                            .background(LinearGradient(colors: genre.colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 14))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .hoverLift()
                }
            }
        }
        .task { if chart.isEmpty { chart = (try? await ChartsAPI().mostPlayed()) ?? [] } }
    }
}

extension Genre {
    var colors: [Color] {
        switch id {
        case 14: [.pink, .red]
        case 18: [.blue, .indigo]
        case 20: [.orange, .brown]
        case 21: [.red, .orange]
        case 15: [.purple, .indigo]
        case 17: [.teal, .green]
        case 6: [.brown, .orange]
        case 11: [.indigo, .teal]
        case 5: [.gray, .black]
        case 7: [.green, .black]
        case 12: [.red, .purple]
        default: [.cyan, .blue]
        }
    }
}

struct GenreView: View {
    let genre: Genre
    @Query private var saved: [Album]
    @State private var albums: [ITunesResult] = []
    @State private var error: CatalogError?
    @State private var isLoading = true
    @State private var attempt = 0

    var body: some View {
        let savedIds = Set(saved.map(\.id))
        ScrollView {
            if isLoading {
                ProgressView().padding(.top, 100)
            } else if let error {
                CatalogErrorView(error: error) { attempt += 1 }.padding(.top, 60)
            } else if albums.isEmpty {
                ContentUnavailableView("Nothing Charting", systemImage: "chart.bar", description: Text("Apple has no \(genre.title) chart right now.")).padding(.top, 60)
            } else {
                LazyVGrid(columns: Layout.cardColumns, spacing: 22) {
                    ForEach(albums, id: \.collectionId) { CatalogAlbumCard(album: $0, isSaved: savedIds.contains(String($0.collectionId ?? 0))) }
                }
                .padding(Layout.margin)
            }
        }
        .navigationTitle("Top \(genre.title) Albums")
        .task(id: attempt) {
            isLoading = true
            error = nil
            do { albums = try await ChartsAPI().top(in: genre) }
            catch is CancellationError { return }
            catch { self.error = error as? CatalogError ?? .unavailable }
            isLoading = false
        }
    }
}
