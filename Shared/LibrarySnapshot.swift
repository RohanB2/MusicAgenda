import Foundation
import SwiftData

/// The whole library as plain values. Used for backups, device sync, and picking up widget changes.
nonisolated struct LibrarySnapshot: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = LibrarySnapshot.currentVersion
    var albums: [AlbumRecord] = []
    var deletions: [String: Date] = [:]

    /// Stable order, so two equal libraries compare (and encode) the same.
    func normalized() -> LibrarySnapshot {
        var copy = self
        copy.albums = albums.map { album in
            var album = album
            album.tracks.sort { $0.id < $1.id }
            return album
        }.sorted { $0.id < $1.id }
        return copy
    }
}

/// A value plus when the user last changed it.
nonisolated struct Stamped<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    var value: Value
    var changedAt: Date?
}

nonisolated struct AlbumRecord: Codable, Equatable, Sendable {
    var id: String
    var title: String
    var artist: String
    var artistId: Int?
    var artworkUrlString: String?
    var releaseDateString: String?
    var totalTimeMillis: Int?
    var discCount: Int?
    var isExplicit: Bool
    var genre: String?
    var dateAdded: Date
    var rating: Stamped<Int?>
    var review: Stamped<String?>
    var queuePosition: Stamped<Double?>
    var tracks: [TrackRecord]
}

nonisolated struct TrackRecord: Codable, Equatable, Sendable {
    var id: String
    var title: String
    var trackNumber: Int
    var discNumber: Int
    var trackTimeMillis: Int?
    var isExplicit: Bool
    var playlistTags: [String]
    var listened: Stamped<Bool>
    var liked: Stamped<Bool>
    var note: Stamped<String?>
}

// MARK: - Merge

/// Combines two libraries. The result doesn't depend on argument order, and merging twice changes nothing,
/// so both devices end up identical whoever goes first.
nonisolated enum LibraryMerge {
    static func merge(_ a: LibrarySnapshot, _ b: LibrarySnapshot) -> LibrarySnapshot {
        let deletions = a.deletions.merging(b.deletions, uniquingKeysWith: max)
        // An album survives a deletion only if it was added again afterwards.
        func isAlive(_ album: AlbumRecord) -> Bool {
            deletions[album.id].map { album.dateAdded > $0 } ?? true
        }

        var byId: [String: AlbumRecord] = [:]
        for album in a.albums + b.albums where isAlive(album) {
            byId[album.id] = byId[album.id].map { merge($0, album) } ?? album
        }
        return LibrarySnapshot(albums: Array(byId.values), deletions: deletions).normalized()
    }

    static func merge(_ a: AlbumRecord, _ b: AlbumRecord) -> AlbumRecord {
        // Descriptive fields come from whichever copy knows more; ties break on content, not order.
        func compare(_ x: AlbumRecord, _ y: AlbumRecord) -> Bool {
            let primaryX = (x.tracks.count, x.genre == nil ? 0 : 1, x.title, x.artworkUrlString ?? "")
            let primaryY = (y.tracks.count, y.genre == nil ? 0 : 1, y.title, y.artworkUrlString ?? "")
            if primaryX != primaryY { return primaryX > primaryY }
            let textX = (x.genre ?? "", x.artist, x.releaseDateString ?? "")
            let textY = (y.genre ?? "", y.artist, y.releaseDateString ?? "")
            if textX != textY { return textX > textY }
            let metaX = (x.artistId ?? -1, x.totalTimeMillis ?? -1, x.discCount ?? -1, x.isExplicit ? 1 : 0)
            let metaY = (y.artistId ?? -1, y.totalTimeMillis ?? -1, y.discCount ?? -1, y.isExplicit ? 1 : 0)
            return metaX >= metaY
        }
        var result = compare(a, b) ? a : b
        result.dateAdded = min(a.dateAdded, b.dateAdded)
        result.rating = newest(a.rating, b.rating) { max($0 ?? 0, $1 ?? 0) == ($0 ?? 0) }
        result.review = newest(a.review, b.review) { ($0 ?? "") >= ($1 ?? "") }
        result.queuePosition = newest(a.queuePosition, b.queuePosition) { ($0 ?? -.infinity) >= ($1 ?? -.infinity) }

        var tracks: [String: TrackRecord] = [:]
        for track in a.tracks + b.tracks {
            tracks[track.id] = tracks[track.id].map { merge($0, track) } ?? track
        }
        result.tracks = tracks.values.sorted { $0.id < $1.id }
        return result
    }

    static func merge(_ a: TrackRecord, _ b: TrackRecord) -> TrackRecord {
        let keyA = (a.title, a.trackNumber, a.discNumber, a.trackTimeMillis ?? -1, a.isExplicit ? 1 : 0)
        let keyB = (b.title, b.trackNumber, b.discNumber, b.trackTimeMillis ?? -1, b.isExplicit ? 1 : 0)
        var result = keyA >= keyB ? a : b
        result.listened = newest(a.listened, b.listened) { x, _ in x }
        result.liked = newest(a.liked, b.liked) { x, _ in x }
        result.note = newest(a.note, b.note) { ($0 ?? "") >= ($1 ?? "") }
        result.playlistTags = Array(Set(a.playlistTags).union(b.playlistTags)).sorted()
        return result
    }

    private static func newest<V>(_ a: Stamped<V>, _ b: Stamped<V>, preferFirstOnTie: (V, V) -> Bool) -> Stamped<V> {
        let (dateA, dateB) = (a.changedAt ?? .distantPast, b.changedAt ?? .distantPast)
        if dateA != dateB { return dateA > dateB ? a : b }
        return preferFirstOnTie(a.value, b.value) ? a : b
    }
}

// MARK: - Reading and writing the database

extension LibrarySnapshot {
    init(context: ModelContext) throws {
        let albums = try context.fetch(FetchDescriptor<Album>()).map(AlbumRecord.init)
        let deletions = try context.fetch(FetchDescriptor<DeletedAlbum>())
        self.init(albums: albums,
                  deletions: Dictionary(deletions.map { ($0.albumId, $0.deletedAt) }, uniquingKeysWith: max))
        self = normalized()
    }

    /// Makes the database match this snapshot, touching only what differs. Doesn't save.
    func apply(to context: ModelContext) throws {
        let existing = Dictionary(try context.fetch(FetchDescriptor<Album>()).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let wanted = Set(albums.map(\.id))
        for (id, album) in existing where !wanted.contains(id) { context.delete(album) }

        for record in albums {
            if let album = existing[record.id] {
                if AlbumRecord(album) != record.sortedTracks { record.update(album, in: context) }
            } else {
                let album = Album(id: record.id, title: record.title, artist: record.artist, dateAdded: record.dateAdded)
                context.insert(album)
                record.update(album, in: context)
            }
        }

        let known = Dictionary(try context.fetch(FetchDescriptor<DeletedAlbum>()).map { ($0.albumId, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, date) in deletions {
            if let row = known[id] {
                if row.deletedAt != date { row.deletedAt = date }
            } else {
                context.insert(DeletedAlbum(albumId: id, deletedAt: date))
            }
        }
    }
}

extension AlbumRecord {
    init(_ album: Album) {
        self.init(id: album.id, title: album.title, artist: album.artist, artistId: album.artistId,
                  artworkUrlString: album.artworkUrlString, releaseDateString: album.releaseDateString,
                  totalTimeMillis: album.totalTimeMillis, discCount: album.discCount, isExplicit: album.isExplicit,
                  genre: album.genre, dateAdded: album.dateAdded,
                  rating: .init(value: album.rating, changedAt: album.ratingChangedAt),
                  review: .init(value: album.review, changedAt: album.reviewChangedAt),
                  queuePosition: .init(value: album.queuePosition, changedAt: album.queueChangedAt),
                  tracks: album.tracks.map(TrackRecord.init).sorted { $0.id < $1.id })
    }

    fileprivate var sortedTracks: AlbumRecord {
        var copy = self
        copy.tracks.sort { $0.id < $1.id }
        return copy
    }

    fileprivate func update(_ album: Album, in context: ModelContext) {
        album.title = title
        album.artist = artist
        album.artistId = artistId
        album.artworkUrlString = artworkUrlString
        album.releaseDateString = releaseDateString
        album.totalTimeMillis = totalTimeMillis
        album.discCount = discCount
        album.isExplicit = isExplicit
        album.genre = genre
        album.dateAdded = dateAdded
        album.rating = rating.value
        album.ratingChangedAt = rating.changedAt
        album.review = review.value
        album.reviewChangedAt = review.changedAt
        album.queuePosition = queuePosition.value
        album.queueChangedAt = queuePosition.changedAt

        let existing = Dictionary(album.tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for record in tracks {
            if let track = existing[record.id] {
                if TrackRecord(track) != record { record.update(track) }
            } else {
                let track = Track(id: record.id, title: record.title, trackNumber: record.trackNumber)
                context.insert(track)
                record.update(track)
                track.album = album
            }
        }
    }
}

extension TrackRecord {
    init(_ track: Track) {
        self.init(id: track.id, title: track.title, trackNumber: track.trackNumber, discNumber: track.discNumber,
                  trackTimeMillis: track.trackTimeMillis, isExplicit: track.isExplicit, playlistTags: track.playlistTags,
                  listened: .init(value: track.isListened, changedAt: track.listenedChangedAt),
                  liked: .init(value: track.isLiked, changedAt: track.likedChangedAt),
                  note: .init(value: track.note, changedAt: track.noteChangedAt))
    }

    fileprivate func update(_ track: Track) {
        track.title = title
        track.trackNumber = trackNumber
        track.discNumber = discNumber
        track.trackTimeMillis = trackTimeMillis
        track.isExplicit = isExplicit
        track.playlistTags = playlistTags
        track.isListened = listened.value
        track.listenedChangedAt = listened.changedAt
        track.isLiked = liked.value
        track.likedChangedAt = liked.changedAt
        track.note = note.value
        track.noteChangedAt = note.changedAt
    }
}
