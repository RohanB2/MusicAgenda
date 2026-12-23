import Foundation
import SwiftData

// Every field added after 1.0 is optional or defaulted, so an existing library
// upgrades in place. The `...ChangedAt` dates let two devices merge edits field by field.

@Model
final class Album {
    @Attribute(.unique) var id: String
    var title: String
    var artist: String
    var artistId: Int?
    var artworkUrlString: String?
    var releaseDateString: String?
    var totalTimeMillis: Int?
    var discCount: Int?
    var isExplicit: Bool = false
    var genre: String?
    var dateAdded: Date

    var rating: Int? // 1-5 stars
    var ratingChangedAt: Date?
    var review: String?
    var reviewChangedAt: Date?

    /// Position in the Agenda's "Up Next" order. Lower comes first; nil falls back to date added.
    var queuePosition: Double?
    var queueChangedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \Track.album)
    var tracks: [Track] = []

    init(id: String, title: String, artist: String, artistId: Int? = nil, artworkUrlString: String? = nil,
         releaseDateString: String? = nil, totalTimeMillis: Int? = nil, discCount: Int? = nil,
         isExplicit: Bool = false, genre: String? = nil, dateAdded: Date = .now) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artistId = artistId
        self.artworkUrlString = artworkUrlString
        self.releaseDateString = releaseDateString
        self.totalTimeMillis = totalTimeMillis
        self.discCount = discCount
        self.isExplicit = isExplicit
        self.genre = genre
        self.dateAdded = dateAdded
    }
}

@Model
final class Track {
    @Attribute(.unique) var id: String
    var title: String
    var trackNumber: Int
    var discNumber: Int = 1
    var isListened: Bool
    var listenedChangedAt: Date?
    var isLiked: Bool
    var likedChangedAt: Date?
    var playlistTags: [String]
    var trackTimeMillis: Int?
    var isExplicit: Bool = false
    var note: String?
    var noteChangedAt: Date?

    var album: Album?

    init(id: String, title: String, trackNumber: Int, discNumber: Int = 1, trackTimeMillis: Int? = nil,
         isExplicit: Bool = false, isListened: Bool = false, isLiked: Bool = false, playlistTags: [String] = []) {
        self.id = id
        self.title = title
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.trackTimeMillis = trackTimeMillis
        self.isExplicit = isExplicit
        self.isListened = isListened
        self.isLiked = isLiked
        self.playlistTags = playlistTags
    }
}

/// Remembers a removal so that syncing with another device doesn't bring the album back.
@Model
final class DeletedAlbum {
    @Attribute(.unique) var albumId: String
    var deletedAt: Date

    init(albumId: String, deletedAt: Date = .now) {
        self.albumId = albumId
        self.deletedAt = deletedAt
    }
}

// MARK: - Derived state

enum AlbumStatus: String, CaseIterable, Identifiable, Hashable {
    case agenda, inProgress, completed
    var id: String { rawValue }

    var title: String {
        switch self {
        case .agenda: "Agenda"
        case .inProgress: "In Progress"
        case .completed: "Completed"
        }
    }

    var icon: String {
        switch self {
        case .agenda: "tray.fill"
        case .inProgress: "play.circle.fill"
        case .completed: "checkmark.seal.fill"
        }
    }
}

extension Album {
    var listenedCount: Int { tracks.reduce(0) { $0 + ($1.isListened ? 1 : 0) } }

    var progress: Double { tracks.isEmpty ? 0 : Double(listenedCount) / Double(tracks.count) }

    var status: AlbumStatus {
        let listened = listenedCount
        if listened == 0 { return .agenda }
        return listened < tracks.count ? .inProgress : .completed
    }

    var sortedTracks: [Track] {
        tracks.sorted { ($0.discNumber, $0.trackNumber, $0.id) < ($1.discNumber, $1.trackNumber, $1.id) }
    }

    var nextTrack: Track? { sortedTracks.first { !$0.isListened } }

    /// When the last track was checked off. Nil for albums finished before dates were recorded.
    var completedAt: Date? {
        status == .completed ? tracks.compactMap(\.listenedChangedAt).max() : nil
    }

    var lastActivity: Date { tracks.compactMap(\.listenedChangedAt).max() ?? dateAdded }

    var durationMillis: Int {
        let sum = tracks.reduce(0) { $0 + ($1.trackTimeMillis ?? 0) }
        return sum > 0 ? sum : (totalTimeMillis ?? 0)
    }
}
