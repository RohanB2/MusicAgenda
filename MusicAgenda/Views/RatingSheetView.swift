import SwiftData
import SwiftUI

/// Rate and review an album, with room for notes on each track.
struct RatingSheetView: View {
    let album: Album
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var review = ""
    @State private var notes: [String: String] = [:]
    @State private var original: (review: String, notes: [String: String]) = ("", [:])

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        ArtworkView(url: album.artworkUrlString, maxPixels: 360, keep: true).frame(width: 140)
                        Text(album.title).font(.title2.bold()).multilineTextAlignment(.center)
                        Text(album.artist).foregroundStyle(.secondary)
                        StarRating(rating: album.rating, font: .title) { library.setRating($0, for: album) }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                Section("Review") {
                    TextField("Review", text: $review, prompt: Text("What did you think?"), axis: .vertical).lineLimit(3...12).labelsHidden()
                }
                Section("Track Notes") {
                    ForEach(album.sortedTracks) { track in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("\(track.trackNumber). \(track.title)").font(.subheadline.weight(.medium))
                                Spacer()
                                if track.isLiked { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.red).accessibilityLabel("Liked") }
                            }
                            TextField("Note", text: Binding(get: { notes[track.id] ?? "" }, set: { notes[track.id] = $0 }),
                                      prompt: Text("Add a note"), axis: .vertical).labelsHidden()
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Rate & Review")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 480, height: 620)
        #endif
        .onAppear {
            review = album.review ?? ""
            notes = Dictionary(uniqueKeysWithValues: album.tracks.compactMap { track in track.note.map { (track.id, $0) } })
            original = (review, notes)
        }
        // Saved once on the way out rather than on every keystroke, however the sheet is closed.
        .onDisappear {
            guard album.modelContext != nil, !album.isDeleted else { return }
            // Only what was edited here, so a change synced in meanwhile isn't overwritten.
            if review != original.review { library.setReview(review, for: album) }
            for track in album.tracks where notes[track.id] ?? "" != original.notes[track.id] ?? "" {
                library.setNote(notes[track.id] ?? "", for: track)
            }
        }
    }
}
