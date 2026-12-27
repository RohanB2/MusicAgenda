import SwiftData
import SwiftUI

/// One album. Shows your copy if it's in the library, and switches over as soon as it's added.
struct AlbumPage: View {
    let id: String
    let catalog: ITunesResult?
    let highlight: String?
    @Query private var saved: [Album]

    init(id: String, catalog: ITunesResult?, highlight: String?) {
        self.id = id
        self.catalog = catalog
        self.highlight = highlight
        _saved = Query(filter: #Predicate { $0.id == id })
    }

    var body: some View {
        if let album = saved.first {
            SavedAlbumDetailView(album: album, highlight: highlight)
        } else if let catalog {
            SearchAlbumDetailView(result: catalog, highlight: highlight)
        } else {
            ContentUnavailableView("Album Removed", systemImage: "trash", description: Text("This album is no longer in your library."))
        }
    }
}

/// The page around an album: backdrop, cover, title block and a track panel.
/// Side by side when there's room, stacked on a phone.
struct AlbumLayout<Details: View, Tracks: View>: View {
    let artworkUrl: String?
    var keepArtwork = false
    let title: String
    let isExplicit: Bool
    let artist: String
    let artistId: Int?
    let facts: [String]
    let releaseDate: String?
    var highlight: String?
    @ViewBuilder var details: Details
    @ViewBuilder var tracks: Tracks

    @Environment(Router.self) private var router
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var isStacked: Bool { sizeClass == .compact }
    #else
    private let isStacked = false
    #endif

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if isStacked {
                        VStack(spacing: 16) {
                            cover.frame(maxWidth: 260)
                            titleBlock(.center)
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        HStack(alignment: .bottom, spacing: 28) {
                            cover.frame(width: 240)
                            titleBlock(.leading)
                            Spacer(minLength: 0)
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) { tracks }.panel()
                    if let releaseDate = Format.longDate(releaseDate) {
                        Text("Released \(releaseDate)").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 1100)
                .padding(Layout.margin)
                .frame(maxWidth: .infinity)
            }
            .task(id: highlight) {
                guard let highlight else { return }
                try? await Task.sleep(for: .milliseconds(600))
                withAnimation { proxy.scrollTo(highlight, anchor: .center) }
            }
        }
        .background { BlurredBackdrop(url: artworkUrl, keep: keepArtwork) }
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
    }

    private var cover: some View {
        ArtworkView(url: artworkUrl, maxPixels: 600, cornerRadius: 14, keep: keepArtwork)
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }

    private func titleBlock(_ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(isStacked ? .title.bold() : .system(size: 36, weight: .heavy)).lineLimit(3).minimumScaleFactor(0.7)
                if isExplicit { ExplicitBadge() }
            }
            Button {
                if let artistId { router.push(.artist(id: artistId, name: artist)) }
            } label: {
                Text(artist).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .disabled(artistId == nil)
            Text(facts.filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
            details
        }
        .multilineTextAlignment(alignment == .center ? .center : .leading)
    }
}

/// Splits tracks into discs with dividers, naming the discs when there's more than one.
struct DiscList<Item, ID: Hashable, Row: View>: View {
    let items: [Item]
    let id: KeyPath<Item, ID>
    let disc: (Item) -> Int
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        let discs = Dictionary(grouping: items, by: disc)
        let numbers = discs.keys.sorted()
        ForEach(numbers, id: \.self) { number in
            if numbers.count > 1 {
                Text("Disc \(number)").font(.headline).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.top, number == numbers.first ? 14 : 22).padding(.bottom, 6)
            }
            let tracks = discs[number] ?? []
            ForEach(tracks, id: id) { track in
                row(track)
                if track[keyPath: id] != tracks.last?[keyPath: id] { Divider().padding(.leading, 52) }
            }
        }
    }
}

extension View {
    func trackRowBackground(highlighted: Bool) -> some View { modifier(TrackRowBackground(highlighted: highlighted)) }
}

private struct TrackRowBackground: ViewModifier {
    let highlighted: Bool
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .background(highlighted ? Color.accentColor.opacity(0.18) : .primary.opacity(isHovering ? 0.05 : 0))
            .onHover { isHovering = $0 }
    }
}
