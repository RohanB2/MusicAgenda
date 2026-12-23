import SwiftUI

/// An album from the catalog that isn't in the library yet.
struct SearchAlbumDetailView: View {
    let result: ITunesResult
    var highlight: String?

    @Environment(Library.self) private var library
    @Environment(\.openURL) private var openURL
    @State private var tracks: [ITunesResult] = []
    @State private var details: ITunesResult?
    @State private var error: CatalogError?
    @State private var isLoading = true
    @State private var isAdding = false
    @State private var attempt = 0

    private var album: ITunesResult { details ?? result }
    private var albumId: String { String(result.collectionId ?? 0) }

    var body: some View {
        AlbumLayout(
            artworkUrl: album.artworkUrl100, title: album.displayTitle, isExplicit: album.isExplicit,
            artist: album.artistName ?? "Unknown Artist", artistId: album.artistId,
            facts: [Format.year(album.releaseDate) ?? "", album.primaryGenreName ?? ""]
                + (tracks.isEmpty ? [] : ["\(tracks.count) tracks", Format.duration(tracks.reduce(0) { $0 + ($1.trackTimeMillis ?? 0) })]),
            releaseDate: album.releaseDate, highlight: tracks.isEmpty ? nil : highlight
        ) {
            Button(action: add) {
                Label(isAdding ? "Adding…" : "Add to Agenda", systemImage: "plus").font(.headline).padding(.horizontal, 8).padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(tracks.isEmpty || isAdding)
            .padding(.top, 6)
        } tracks: {
            if isLoading {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            } else if let error {
                CatalogErrorView(error: error) { attempt += 1 }.padding(.vertical, 24)
            } else if tracks.isEmpty {
                ContentUnavailableView("No Tracks Listed", systemImage: "music.note.list",
                                       description: Text("Apple has no track list for this album, so it can't be tracked."))
                    .padding(.vertical, 24)
            } else {
                DiscList(items: tracks, id: \.trackId, disc: { $0.discNumber ?? 1 }) { row($0).id(String($0.trackId ?? 0)) }
            }
        }
        .task(id: attempt) { await load() }
    }

    private func row(_ track: ITunesResult) -> some View {
        HStack(spacing: 10) {
            Text("\(track.trackNumber ?? 0)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 26, alignment: .trailing)
            Text(track.trackName ?? "Unknown Track").fontWeight(.medium).lineLimit(2)
            if track.trackExplicitness == "explicit" { ExplicitBadge() }
            Spacer(minLength: 4)
            Text(Format.trackLength(track.trackTimeMillis)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            Button {
                if let id = track.trackId, let url = AppleMusic.url(album: albumId, track: String(id)) { openURL(url) }
            } label: {
                Image(systemName: "play.fill").font(.caption).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(track.trackName ?? "track") in Apple Music")
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 7)
        .trackRowBackground(highlighted: String(track.trackId ?? 0) == highlight)
    }

    private func load() async {
        guard let id = result.collectionId else { return }
        isLoading = true
        error = nil
        do {
            let found = try await ITunesAPI.shared.fetchAlbum(id: id)
            details = found.album
            tracks = found.tracks
        } catch is CancellationError {
            return
        } catch {
            self.error = error as? CatalogError ?? .unavailable
        }
        isLoading = false
    }

    private func add() {
        isAdding = true
        Task {
            do { try await library.add(result) } catch { library.problem = error.localizedDescription }
            isAdding = false
        }
    }
}
