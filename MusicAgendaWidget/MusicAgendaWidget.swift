import AppIntents
import SwiftData
import SwiftUI
import WidgetKit

struct WidgetTrack: Identifiable {
    let id: String
    let title: String
    let trackNumber: Int
}

struct WidgetAlbum: Identifiable {
    let id: String
    let title: String
    let artist: String
    let progress: Double
    let artwork: CGImage?
    let unlistenedTracks: [WidgetTrack]

    var url: URL? { URL(string: "musicagenda://album/\(id)") }
}

struct LibraryEntry: TimelineEntry {
    let date: Date
    let albums: [WidgetAlbum]

    static let sample = LibraryEntry(date: .now, albums: [
        WidgetAlbum(id: "sample", title: "Album Title", artist: "Artist", progress: 0.4, artwork: nil,
                    unlistenedTracks: (4...11).map { WidgetTrack(id: "\($0)", title: "Track Name", trackNumber: $0) }),
    ])
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> LibraryEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (LibraryEntry) -> Void) {
        Task {
            let entry = await currentEntry()
            completion(context.isPreview && entry.albums.isEmpty ? .sample : entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LibraryEntry>) -> Void) {
        // The app and the checkboxes reload the widget whenever something changes, so there's nothing to poll for.
        Task { completion(Timeline(entries: [await currentEntry()], policy: .never)) }
    }

    private func currentEntry() async -> LibraryEntry {
        guard let container = try? LibraryStore.makeContainer(),
              let all = try? ModelContext(container).fetch(FetchDescriptor<Album>()) else { return LibraryEntry(date: .now, albums: []) }
        let current = all.filter { $0.status == .inProgress }.sorted { $0.lastActivity > $1.lastActivity }.prefix(3)

        var albums: [WidgetAlbum] = []
        for album in current {
            var artwork: CGImage?
            if let url = ArtworkCache.url(album.artworkUrlString, size: 200) {
                artwork = await ArtworkCache.shared.image(for: url, maxPixels: 200, keep: true)
            }
            let tracks = album.sortedTracks.filter { !$0.isListened }.prefix(10)
                .map { WidgetTrack(id: $0.id, title: $0.title, trackNumber: $0.trackNumber) }
            albums.append(WidgetAlbum(id: album.id, title: album.title, artist: album.artist, progress: album.progress,
                                      artwork: artwork, unlistenedTracks: tracks))
        }
        return LibraryEntry(date: .now, albums: albums)
    }
}

struct MusicAgendaWidgetEntryView: View {
    let entry: LibraryEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if entry.albums.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "play.circle.fill").font(.system(size: 30))
                Text("Nothing in Progress").font(.subheadline).multilineTextAlignment(.center)
            }
            .foregroundStyle(.white.opacity(0.7))
        } else {
            switch family {
            case .systemSmall: SmallAlbumView(album: entry.albums[0])
            case .systemLarge:
                let tracksEach = [8, 4, 2][min(entry.albums.count, 3) - 1]
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(entry.albums) { album in
                        if album.id != entry.albums.first?.id { Divider().overlay(.white.opacity(0.3)) }
                        AlbumWidgetRow(album: album, maxTracks: tracksEach)
                    }
                    Spacer(minLength: 0)
                }
            default:
                VStack(alignment: .leading) {
                    AlbumWidgetRow(album: entry.albums[0], maxTracks: 3)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

private struct Cover: View {
    let image: CGImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } else { Color.white.opacity(0.2) }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 6))
    }
}

private struct TrackButton: View {
    let track: WidgetTrack
    var showsNumber = true

    var body: some View {
        Button(intent: MarkTrackListenedIntent(trackId: track.id)) {
            HStack(spacing: 8) {
                Image(systemName: "circle").font(.system(size: 14))
                if showsNumber { Text("\(track.trackNumber).").foregroundStyle(.white.opacity(0.7)).frame(minWidth: 18, alignment: .trailing) }
                Text(track.title).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Mark \(track.title) listened")
    }
}

private struct SmallAlbumView: View {
    let album: WidgetAlbum

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Cover(image: album.artwork, size: 48)
            Spacer(minLength: 0)
            Text(album.title).font(.headline).lineLimit(1)
            ProgressView(value: album.progress).tint(.white)
            if let next = album.unlistenedTracks.first { TrackButton(track: next, showsNumber: false) }
        }
        .foregroundStyle(.white)
        .widgetURL(album.url)
    }
}

private struct AlbumWidgetRow: View {
    let album: WidgetAlbum
    let maxTracks: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Link(destination: album.url ?? URL(string: "musicagenda://")!) {
                HStack(spacing: 12) {
                    Cover(image: album.artwork, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(album.title).font(.headline).lineLimit(1)
                        Text(album.artist).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
            ForEach(album.unlistenedTracks.prefix(maxTracks)) { TrackButton(track: $0) }
        }
        .foregroundStyle(.white)
    }
}

struct MusicAgendaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: LibraryStore.widgetKind, provider: Provider()) { entry in
            MusicAgendaWidgetEntryView(entry: entry).containerBackground(for: .widget) {
                ZStack {
                    Color.black
                    if let image = entry.albums.first?.artwork {
                        Image(decorative: image, scale: 1).resizable().scaledToFill().blur(radius: 40).overlay(.black.opacity(0.55))
                    }
                }
            }
        }
        .configurationDisplayName("In Progress")
        .description("Check off tracks from the albums you're listening to.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
