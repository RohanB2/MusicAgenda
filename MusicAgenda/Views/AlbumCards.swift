import SwiftData
import SwiftUI

/// A catalog album in a grid. Shows whether it's already in the library, and adds it in one click.
struct CatalogAlbumCard: View {
    let album: ITunesResult
    var editions: [ITunesResult] = []
    /// Shown instead of the artist where the artist is already obvious.
    var subtitle: String?
    let isSaved: Bool
    var onOpen: () -> Void = {}

    @Environment(Router.self) private var router

    var body: some View {
        Button {
            onOpen()
            router.push(.catalog(album))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                ArtworkView(url: album.artworkUrl100, maxPixels: 440)
                    .hoverLift()
                    .padding(.bottom, 4)
                HStack(spacing: 4) {
                    Text(album.displayTitle).font(.headline).lineLimit(1)
                    if album.isExplicit { ExplicitBadge() }
                }
                Text(subtitle ?? album.artistName ?? "Unknown Artist").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) { QuickAddButton(album: album, isSaved: isSaved).padding(8) }
        .contextMenu {
            if let id = album.artistId, let name = album.artistName {
                Button("Go to Artist", systemImage: "music.mic") { router.push(.artist(id: id, name: name)) }
            }
            if !editions.isEmpty {
                Menu("Other Versions") {
                    ForEach(editions, id: \.collectionId) { edition in
                        Button("\(edition.collectionName ?? "")\(edition.isExplicit ? " (Explicit)" : "")") { router.push(.catalog(edition)) }
                    }
                }
            }
            if let url = AppleMusic.url(album: String(album.collectionId ?? 0)) { Link("Open in Apple Music", destination: url) }
        }
    }
}

struct QuickAddButton: View {
    let album: ITunesResult
    let isSaved: Bool
    @Environment(Library.self) private var library
    @State private var isAdding = false

    var body: some View {
        Button {
            isAdding = true
            Task {
                do { try await library.add(album) } catch { library.problem = error.localizedDescription }
                isAdding = false
            }
        } label: {
            ZStack {
                Circle().fill(isSaved ? AnyShapeStyle(.green) : AnyShapeStyle(.black.opacity(0.55)))
                if isAdding {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Image(systemName: isSaved ? "checkmark" : "plus").font(.footnote.bold()).foregroundStyle(.white)
                }
            }
            .frame(width: 28, height: 28)
            .padding(8) // A comfortable target around a small circle.
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(-8)
        .disabled(isSaved || isAdding)
        .sensoryFeedback(.success, trigger: isSaved) { _, new in new }
        .accessibilityLabel(isSaved ? "In your library" : "Add \(album.displayTitle) to Agenda")
        .help(isSaved ? "In your library" : "Add to Agenda")
    }
}

/// A library album in a grid.
struct SavedAlbumCard: View {
    let album: Album
    var showsProgress = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ArtworkView(url: album.artworkUrlString, maxPixels: 440, keep: true)
                .hoverLift()
                .padding(.bottom, 4)
            if album.rating != nil { StarRating(rating: album.rating, font: .caption2) }
            HStack(spacing: 4) {
                Text(album.title).font(.headline).lineLimit(1)
                if album.isExplicit { ExplicitBadge() }
            }
            Text(album.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            if showsProgress, album.status == .inProgress {
                ProgressView(value: album.progress).accessibilityLabel("\(album.listenedCount) of \(album.tracks.count) listened")
            }
        }
        .contentShape(.rect)
    }
}

/// A library album in a list.
struct SavedAlbumRow: View {
    let album: Album

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: album.artworkUrlString, size: ArtworkSize.small, maxPixels: 180, cornerRadius: 6, keep: true)
                .frame(width: 56)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(album.title).font(.headline).lineLimit(1)
                    if album.isExplicit { ExplicitBadge() }
                }
                Text(album.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                switch album.status {
                case .agenda:
                    Text("\(album.tracks.count) tracks · \(Format.duration(album.durationMillis))").font(.caption).foregroundStyle(.secondary)
                case .inProgress:
                    ProgressView(value: album.progress)
                    if let next = album.nextTrack {
                        Text("Next: \(next.title)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                case .completed:
                    StarRating(rating: album.rating, font: .caption2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }
}

/// The actions available on a library album wherever it appears.
struct SavedAlbumMenu: View {
    let album: Album
    var onReview: () -> Void
    var onRemove: () -> Void
    @Environment(Library.self) private var library
    @Environment(Router.self) private var router

    var body: some View {
        if album.status != .completed {
            Button("Mark All Listened", systemImage: "checkmark.circle") { library.setAllListened(true, for: album) }
        }
        if album.status != .agenda {
            Button("Mark All Unlistened", systemImage: "arrow.uturn.backward") { library.setAllListened(false, for: album) }
        }
        Button("Rate & Review…", systemImage: "star", action: onReview)
        Divider()
        if let id = album.artistId {
            Button("Go to Artist", systemImage: "music.mic") { router.push(.artist(id: id, name: album.artist)) }
        }
        if let url = AppleMusic.url(album: album.id) { Link(destination: url) { Label("Open in Apple Music", systemImage: "play") } }
        Divider()
        Button("Remove from Library…", systemImage: "trash", role: .destructive, action: onRemove)
    }
}

extension View {
    func confirmRemoval(of album: Binding<Album?>, library: Library, afterwards: @escaping () -> Void = {}) -> some View {
        confirmationDialog("Remove “\(album.wrappedValue?.title ?? "")”?",
                           isPresented: Binding(get: { album.wrappedValue != nil }, set: { if !$0 { album.wrappedValue = nil } }),
                           titleVisibility: .visible, presenting: album.wrappedValue) { target in
            Button("Remove", role: .destructive) {
                afterwards()
                library.remove(target)
            }
        } message: { _ in
            Text("Its progress, rating, review and notes will be deleted on all your synced devices.")
        }
    }
}
