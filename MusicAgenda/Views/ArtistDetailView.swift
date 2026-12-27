import SwiftData
import SwiftUI

struct ArtistDetailView: View {
    let artistId: Int
    let artistName: String

    @Query private var saved: [Album]
    @State private var releases: [AlbumHit] = []
    @State private var error: CatalogError?
    @State private var isLoading = true
    @State private var attempt = 0

    var body: some View {
        let savedIds = Set(saved.map(\.id))
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else if let error {
                    CatalogErrorView(error: error) { attempt += 1 }.padding(.top, 60)
                } else if releases.isEmpty {
                    ContentUnavailableView("No Albums Found", systemImage: "music.mic").padding(.top, 60)
                } else {
                    section("Albums", releases.filter { $0.album.releaseKind == .album }, savedIds)
                    section("Singles & EPs", releases.filter { $0.album.releaseKind != .album }, savedIds)
                }
            }
            .padding(Layout.margin)
        }
        .navigationTitle(artistName)
        .task(id: attempt) { await load() }
    }

    @ViewBuilder private func section(_ title: String, _ hits: [AlbumHit], _ savedIds: Set<String>) -> some View {
        if !hits.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: title) { Text("\(hits.count)").foregroundStyle(.secondary) }
                LazyVGrid(columns: Layout.cardColumns, spacing: 22) {
                    ForEach(hits.map { $0.leading(withSaved: savedIds) }) { hit in
                        CatalogAlbumCard(album: hit.album, editions: hit.editions,
                                         subtitle: hit.album.artistId == artistId ? Format.year(hit.album.releaseDate) : nil,
                                         isSaved: savedIds.contains(String(hit.id)))
                    }
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        error = nil
        do {
            releases = SearchRanker(query: artistName).groupEditions(try await ITunesAPI.shared.fetchAlbums(forArtistId: artistId))
        } catch is CancellationError {
            return
        } catch {
            self.error = error as? CatalogError ?? .unavailable
        }
        isLoading = false
    }
}
