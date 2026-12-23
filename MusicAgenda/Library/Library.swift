import Foundation
import Observation
import SwiftData
import WidgetKit

/// Every change to the library goes through here, so each one is dated, saved,
/// shown in the widget and offered to the other device.
@Observable
final class Library {
    @ObservationIgnored let container: ModelContainer
    @ObservationIgnored var onLocalChange: (() -> Void)?
    /// Set when something couldn't be saved; the UI shows it as an alert.
    var problem: String?

    var context: ModelContext { container.mainContext }

    init(container: ModelContainer) {
        self.container = container
        container.mainContext.autosaveEnabled = false
    }

    // MARK: Albums

    enum AddError: LocalizedError {
        case noTracks
        var errorDescription: String? { "Apple has no track list for this album, so it can't be tracked." }
    }

    func album(id: String) -> Album? {
        var descriptor = FetchDescriptor<Album>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Adds an album together with its tracks. An album without tracks could never be completed, so that's an error.
    @discardableResult
    func add(_ result: ITunesResult, api: ITunesAPI = .shared) async throws -> Album {
        guard let collectionId = result.collectionId else { throw AddError.noTracks }
        if let existing = album(id: String(collectionId)) { return existing }
        let (details, tracks) = try await api.fetchAlbum(id: collectionId)
        guard !tracks.isEmpty else { throw AddError.noTracks }
        // It may have been added while we waited.
        if let existing = album(id: String(collectionId)) { return existing }

        let source = details ?? result
        let album = Album(
            id: String(collectionId),
            title: source.collectionName ?? result.collectionName ?? "Unknown Album",
            artist: source.artistName ?? result.artistName ?? "Unknown Artist",
            artistId: source.artistId ?? result.artistId,
            artworkUrlString: source.artworkUrl100 ?? result.artworkUrl100,
            releaseDateString: source.releaseDate ?? result.releaseDate,
            totalTimeMillis: tracks.reduce(0) { $0 + ($1.trackTimeMillis ?? 0) },
            discCount: tracks.compactMap(\.discNumber).max(),
            isExplicit: source.isExplicit,
            genre: source.primaryGenreName)
        context.insert(album)
        for item in tracks {
            guard let trackId = item.trackId else { continue }
            let track = Track(id: String(trackId), title: item.trackName ?? "Unknown Track",
                              trackNumber: item.trackNumber ?? 0, discNumber: item.discNumber ?? 1,
                              trackTimeMillis: item.trackTimeMillis, isExplicit: item.trackExplicitness == "explicit")
            context.insert(track)
            track.album = album
        }
        commit()
        keepArtwork(for: album)
        return album
    }

    func remove(_ album: Album) {
        let id = album.id
        if let known = try? context.fetch(FetchDescriptor<DeletedAlbum>(predicate: #Predicate { $0.albumId == id })).first {
            known.deletedAt = .now
        } else {
            context.insert(DeletedAlbum(albumId: id))
        }
        context.delete(album)
        commit()
    }

    func setRating(_ rating: Int?, for album: Album) {
        guard album.rating != rating else { return }
        album.rating = rating
        album.ratingChangedAt = .now
        commit()
    }

    func setReview(_ text: String, for album: Album) {
        let review = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        guard album.review != review else { return }
        album.review = review
        album.reviewChangedAt = .now
        commit()
    }

    /// Checks off, or clears, every track.
    func setAllListened(_ listened: Bool, for album: Album) {
        let now = Date.now
        for track in album.tracks where track.isListened != listened {
            track.isListened = listened
            track.listenedChangedAt = now
        }
        commit()
    }

    /// Stores a new Up Next order.
    func setQueue(_ albums: [Album]) {
        let now = Date.now
        for (index, album) in albums.enumerated() where album.queuePosition != Double(index) {
            album.queuePosition = Double(index)
            album.queueChangedAt = now
        }
        commit()
    }

    // MARK: Tracks

    /// Returns true when this was the last unheard track.
    @discardableResult
    func setListened(_ listened: Bool, for track: Track) -> Bool {
        guard track.isListened != listened else { return false }
        track.isListened = listened
        track.listenedChangedAt = .now
        commit()
        return listened && track.album?.status == .completed
    }

    func toggleLiked(_ track: Track) {
        track.isLiked.toggle()
        track.likedChangedAt = .now
        commit()
    }

    func setNote(_ text: String, for track: Track) {
        let note = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        guard track.note != note else { return }
        track.note = note
        track.noteChangedAt = .now
        commit()
    }

    // MARK: Saving and merging

    private func commit() {
        save()
        onLocalChange?()
    }

    private func save() {
        do {
            if context.hasChanges { try context.save() }
        } catch {
            context.rollback()
            problem = "Your last change couldn't be saved. \(error.localizedDescription)"
        }
        WidgetCenter.shared.reloadTimelines(ofKind: LibraryStore.widgetKind)
    }

    func snapshot() throws -> LibrarySnapshot { try LibrarySnapshot(context: context) }

    /// Folds another copy of the library into this one. Returns the combined library.
    @discardableResult
    func merge(_ other: LibrarySnapshot) throws -> LibrarySnapshot {
        let mine = try snapshot()
        let merged = LibraryMerge.merge(mine, other)
        if merged != mine {
            try merged.apply(to: context)
            save()
            for album in try context.fetch(FetchDescriptor<Album>()) { keepArtwork(for: album) }
        }
        return merged
    }

    /// Picks up tracks checked off in the widget, which runs in its own process.
    /// The main context keeps its old values, so read the file separately and merge.
    func refreshFromDisk() {
        guard let url = container.configurations.first?.url, !container.configurations.contains(where: \.isStoredInMemoryOnly) else { return }
        do {
            let disk = try LibraryStore.makeContainer(at: url)
            try merge(LibrarySnapshot(context: ModelContext(disk)))
        } catch {
            problem = "Changes from the widget couldn't be loaded. \(error.localizedDescription)"
        }
    }

    // MARK: Backup

    func exportBackup() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(snapshot())
    }

    /// Adds a backup's contents to the library. Albums removed since the backup come back.
    func restoreBackup(_ data: Data) throws -> Int {
        var backup = try JSONDecoder().decode(LibrarySnapshot.self, from: data)
        let current = try snapshot()
        let now = Date.now
        for index in backup.albums.indices {
            if let deleted = current.deletions[backup.albums[index].id], backup.albums[index].dateAdded <= deleted {
                backup.albums[index].dateAdded = now
            }
        }
        backup.deletions = [:]
        try merge(backup)
        onLocalChange?()
        return backup.albums.count
    }

    // MARK: Artwork

    /// Saves the covers for offline use and for the widget.
    func keepArtwork(for album: Album) {
        let urls = ArtworkSize.kept.compactMap { ArtworkCache.url(album.artworkUrlString, size: $0) }
        Task.detached(priority: .utility) {
            for url in urls { _ = await ArtworkCache.shared.data(for: url, keep: true) }
        }
    }
}

nonisolated enum ArtworkSize {
    static let small = 200
    static let large = 600
    static let kept = [small, large]
}
