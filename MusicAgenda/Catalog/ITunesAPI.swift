import Foundation

nonisolated struct ITunesSearchResponse: Codable, Sendable {
    let results: [ITunesResult]
}

/// One row from Apple's catalog. The same shape covers albums, songs and artists.
nonisolated struct ITunesResult: Codable, Hashable, Sendable {
    var wrapperType: String?
    var collectionType: String?

    var collectionId: Int?
    var collectionName: String?
    var collectionArtistId: Int?
    var collectionArtistName: String?
    var artistId: Int?
    var artistName: String?
    var artworkUrl100: String?
    var releaseDate: String?
    var primaryGenreName: String?

    var trackId: Int?
    var trackName: String?
    var trackNumber: Int?
    var trackTimeMillis: Int?

    var discNumber: Int?
    var discCount: Int?
    var trackCount: Int?

    var trackExplicitness: String?
    var collectionExplicitness: String?
}

nonisolated enum ReleaseKind: Int, Sendable, Comparable {
    case album, ep, single
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

nonisolated extension ITunesResult {
    var isExplicit: Bool { collectionExplicitness == "explicit" }

    var releaseKind: ReleaseKind {
        let name = collectionName ?? ""
        if name.hasSuffix(" - Single") { return .single }
        if name.hasSuffix(" - EP") { return .ep }
        return .album
    }

    /// The album title without Apple's " - Single" and " - EP" endings.
    var displayTitle: String {
        var name = collectionName ?? "Unknown Album"
        for suffix in [" - Single", " - EP"] where name.hasSuffix(suffix) { name.removeLast(suffix.count) }
        return name
    }

    /// The album a song belongs to, shaped like an album result.
    var parentAlbum: ITunesResult? {
        guard collectionId != nil, collectionName != nil else { return nil }
        var album = ITunesResult()
        album.wrapperType = "collection"
        album.collectionId = collectionId
        album.collectionName = collectionName
        // On compilations and collaborations the song's artist isn't the album's.
        album.artistId = collectionArtistId ?? artistId
        album.artistName = collectionArtistName ?? artistName
        album.artworkUrl100 = artworkUrl100
        album.releaseDate = releaseDate
        album.primaryGenreName = primaryGenreName
        album.discCount = discCount
        album.trackCount = trackCount
        album.collectionExplicitness = collectionExplicitness
        return album
    }
}

nonisolated enum CatalogError: LocalizedError, Equatable {
    case offline, rateLimited, unavailable

    var title: String {
        switch self {
        case .offline: "You're Offline"
        case .rateLimited: "Too Many Searches"
        case .unavailable: "Apple Music Isn't Responding"
        }
    }

    var errorDescription: String? {
        switch self {
        case .offline: "Check your connection and try again. Your library still works offline."
        case .rateLimited: "Apple limits how often the catalog can be searched. Wait a minute, then try again."
        case .unavailable: "Something went wrong on Apple's side. Try again in a moment."
        }
    }

    var icon: String {
        switch self {
        case .offline: "wifi.slash"
        case .rateLimited: "hourglass"
        case .unavailable: "exclamationmark.icloud"
        }
    }
}

/// Client for Apple's public catalog. Responses are cached because Apple allows only about 20 requests a minute.
actor ITunesAPI {
    static let shared = ITunesAPI()

    private struct CacheEntry { let data: Data; let date: Date }
    private var cache: [URL: CacheEntry] = [:]
    private let maxAge: TimeInterval = 60 * 60
    private let load: @Sendable (URL) async throws -> (Data, URLResponse)

    init(load: @escaping @Sendable (URL) async throws -> (Data, URLResponse) = { url in
        try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15))
    }) {
        self.load = load
    }

    enum Entity: String, Sendable { case album, song, musicArtist }

    func search(_ term: String, entity: Entity, limit: Int) async throws -> [ITunesResult] {
        try await results("search", ["term": term, "media": "music", "entity": entity.rawValue, "limit": "\(limit)"])
    }

    /// Everything an artist has released, newest first, with duplicate listings removed.
    func fetchAlbums(forArtistId artistId: Int) async throws -> [ITunesResult] {
        let found = try await results("lookup", ["id": "\(artistId)", "entity": "album", "limit": "200"])
        return found.filter { $0.wrapperType == "collection" }
            .sorted { ($0.releaseDate ?? "") > ($1.releaseDate ?? "") }
    }

    /// An album's details and its tracks in playing order.
    func fetchAlbum(id: Int) async throws -> (album: ITunesResult?, tracks: [ITunesResult]) {
        let found = try await results("lookup", ["id": "\(id)", "entity": "song", "limit": "200"])

        // iTunes sometimes returns clean and explicit versions of the same track together.
        var unique: [String: ITunesResult] = [:]
        for track in found where track.wrapperType == "track" && track.trackId != nil {
            guard let number = track.trackNumber else { continue }
            let key = "\(track.discNumber ?? 1)-\(number)"
            if unique[key] == nil || track.trackExplicitness == "explicit" { unique[key] = track }
        }
        let tracks = unique.values.sorted {
            ($0.discNumber ?? 1, $0.trackNumber ?? 0) < ($1.discNumber ?? 1, $1.trackNumber ?? 0)
        }
        return (found.first { $0.wrapperType == "collection" }, tracks)
    }

    private func results(_ path: String, _ query: [String: String]) async throws -> [ITunesResult] {
        var components = URLComponents(string: "https://itunes.apple.com/\(path)")!
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // URLComponents leaves "+" alone, but the server reads it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let data = try await fetch(components.url!)
        do { return try JSONDecoder().decode(ITunesSearchResponse.self, from: data).results }
        catch { throw CatalogError.unavailable }
    }

    func fetch(_ url: URL) async throws -> Data {
        if let hit = cache[url], Date.now.timeIntervalSince(hit.date) < maxAge { return hit.data }
        do {
            let (data, response) = try await load(url)
            switch (response as? HTTPURLResponse)?.statusCode ?? 200 {
            case 200: break
            case 403, 429: throw CatalogError.rateLimited
            default: throw CatalogError.unavailable
            }
            if cache.count > 200 { cache.removeAll() }
            cache[url] = CacheEntry(data: data, date: .now)
            return data
        } catch let error as CatalogError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .cannotFindHost, .cannotConnectToHost, .timedOut:
                throw CatalogError.offline
            default: throw CatalogError.unavailable
            }
        }
    }
}
