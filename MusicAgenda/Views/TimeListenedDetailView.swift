import SwiftData
import SwiftUI

/// Where the listening time went, by artist.
struct TimeListenedDetailView: View {
    @Query private var albums: [Album]

    var body: some View {
        let totals = Dictionary(grouping: albums, by: \.artist).map { artist, albums in
            (artist: artist, artwork: albums.first?.artworkUrlString,
             tracks: albums.reduce(0) { $0 + $1.listenedCount },
             millis: albums.flatMap(\.tracks).reduce(0) { $0 + ($1.isListened ? $1.trackTimeMillis ?? 0 : 0) })
        }.filter { $0.tracks > 0 }.sorted { ($0.millis, $1.artist) > ($1.millis, $0.artist) }
        let longest = totals.first?.millis ?? 1

        Group {
            if totals.isEmpty {
                ContentUnavailableView("Nothing Listened Yet", systemImage: "clock", description: Text("Check off a track to start the clock."))
            } else {
                List(totals, id: \.artist) { item in
                    HStack(spacing: 12) {
                        ArtworkView(url: item.artwork, size: ArtworkSize.small, maxPixels: 120, cornerRadius: 22, keep: true).frame(width: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.artist).font(.headline).lineLimit(1)
                                Spacer()
                                Text(Format.duration(item.millis)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            ProgressView(value: Double(item.millis), total: Double(max(longest, 1))).tint(.orange)
                            Text("\(item.tracks) track\(item.tracks == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .navigationTitle("Time Listened")
    }
}

struct LikedTracksView: View {
    @Query(filter: #Predicate<Track> { $0.isLiked }) private var tracks: [Track]
    @Environment(Library.self) private var library
    @Environment(Router.self) private var router

    var body: some View {
        let sorted = tracks.sorted { ($0.likedChangedAt ?? .distantPast, $1.title) > ($1.likedChangedAt ?? .distantPast, $0.title) }
        Group {
            if sorted.isEmpty {
                ContentUnavailableView("No Liked Tracks", systemImage: "heart", description: Text("Tap the heart next to a track to keep it here."))
            } else {
                List(sorted) { track in
                    HStack(spacing: 12) {
                        Button {
                            if let album = track.album { router.push(.album(id: album.id, catalog: nil, highlight: track.id)) }
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkView(url: track.album?.artworkUrlString, size: ArtworkSize.small, maxPixels: 120, cornerRadius: 5, keep: true).frame(width: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title).fontWeight(.medium).lineLimit(1)
                                    Text("\(track.album?.artist ?? "") · \(track.album?.title ?? "")").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        Button { withAnimation { library.toggleLiked(track) } } label: {
                            Image(systemName: "heart.fill").foregroundStyle(.red).frame(width: 36, height: 36).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Unlike \(track.title)")
                    }
                }
            }
        }
        .navigationTitle("Liked Tracks")
    }
}
