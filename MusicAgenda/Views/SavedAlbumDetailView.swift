import SwiftUI

/// An album in the library: progress, rating, review and per-track state.
struct SavedAlbumDetailView: View {
    let album: Album
    var highlight: String?

    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var showReview = false
    @State private var albumToRemove: Album?
    @State private var noteTrack: Track?

    var body: some View {
        AlbumLayout(
            artworkUrl: album.artworkUrlString, keepArtwork: true, title: album.title, isExplicit: album.isExplicit,
            artist: album.artist, artistId: album.artistId,
            facts: [Format.year(album.releaseDateString) ?? "", album.genre ?? "", "\(album.tracks.count) tracks", Format.duration(album.durationMillis)],
            releaseDate: album.releaseDateString, highlight: highlight
        ) {
            if album.rating != nil || album.status == .completed {
                StarRating(rating: album.rating) { library.setRating($0, for: album) }
            }
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: album.progress).tint(.primary)
                Text("\(album.listenedCount) of \(album.tracks.count) listened").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 420)
            .padding(.top, 6)
            .accessibilityElement(children: .combine)
        } tracks: {
            if let review = album.review {
                Button { showReview = true } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your Review").font(.headline)
                        Text(review).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the review for editing")
                Divider()
            }
            DiscList(items: album.sortedTracks, id: \.id, disc: \.discNumber) { track in
                SavedTrackRow(track: track, albumId: album.id, highlighted: track.id == highlight,
                              onNote: { noteTrack = track }, onCompleted: { showReview = true })
                    .id(track.id)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    SavedAlbumMenu(album: album, onReview: { showReview = true }, onRemove: { albumToRemove = album })
                } label: {
                    Label("Album Actions", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showReview) { RatingSheetView(album: album) }
        .sheet(item: $noteTrack) { NoteEditor(track: $0) }
        .confirmRemoval(of: $albumToRemove, library: library) { dismiss() }
    }
}

private struct SavedTrackRow: View {
    let track: Track
    let albumId: String
    let highlighted: Bool
    let onNote: () -> Void
    let onCompleted: () -> Void

    @Environment(Library.self) private var library
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Image(systemName: track.isListened ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(track.isListened ? Color.accentColor : .secondary)
                        .contentTransition(.symbolEffect(.replace))
                    Text("\(track.trackNumber)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 20, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(track.title).fontWeight(.medium).foregroundStyle(track.isListened ? .secondary : .primary).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                                .multilineTextAlignment(.leading)
                            if track.isExplicit { ExplicitBadge() }
                        }
                        if let note = track.note {
                            Text(note).font(.caption).italic().foregroundStyle(.secondary).multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(track.trackNumber), \(track.title)")
            .accessibilityValue(track.isListened ? "Listened" : "Not listened")
            .accessibilityAddTraits(track.isListened ? .isSelected : [])

            if !typeSize.isAccessibilitySize { // The title needs the room.
                Text(Format.trackLength(track.trackTimeMillis)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }

            Button { library.toggleLiked(track) } label: {
                Image(systemName: track.isLiked ? "heart.fill" : "heart")
                    .foregroundStyle(track.isLiked ? .red : .secondary)
                    .symbolEffect(.bounce, value: track.isLiked)
                    .frame(width: 32, height: 36).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(track.isLiked ? "Unlike \(track.title)" : "Like \(track.title)")

            Menu { actions } label: {
                Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 28, height: 36).contentShape(.rect)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel("More for \(track.title)")
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 7)
        .trackRowBackground(highlighted: highlighted)
        .contextMenu { actions }
        .sensoryFeedback(.impact(weight: .light), trigger: track.isListened)
    }

    @ViewBuilder private var actions: some View {
        Button("Play in Apple Music", systemImage: "play") {
            if let url = AppleMusic.url(album: albumId, track: track.id) { openURL(url) }
        }
        Button(track.note == nil ? "Add Note…" : "Edit Note…", systemImage: "text.bubble", action: onNote)
        if track.note != nil {
            Button("Delete Note", systemImage: "trash", role: .destructive) { withAnimation { library.setNote("", for: track) } }
        }
    }

    private func toggle() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            if library.setListened(!track.isListened, for: track) { onCompleted() }
        }
    }
}

struct NoteEditor: View {
    let track: Track
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .focused($isFocused)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(12)
                .navigationTitle(track.title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            library.setNote(text, for: track)
                            dismiss()
                        }
                    }
                }
        }
        #if os(macOS)
        .frame(width: 420, height: 220)
        #else
        .presentationDetents([.medium, .large])
        #endif
        .onAppear {
            text = track.note ?? ""
            isFocused = true
        }
    }
}
