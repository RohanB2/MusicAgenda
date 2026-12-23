import Foundation

nonisolated struct Genre: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String

    static let all: [Genre] = [
        Genre(id: 14, title: "Pop"), Genre(id: 18, title: "Hip-Hop"),
        Genre(id: 20, title: "Alternative"), Genre(id: 21, title: "Rock"),
        Genre(id: 15, title: "R&B"), Genre(id: 17, title: "Dance"),
        Genre(id: 6, title: "Country"), Genre(id: 11, title: "Jazz"),
        Genre(id: 5, title: "Classical"), Genre(id: 7, title: "Electronic"),
        Genre(id: 12, title: "Latin"), Genre(id: 16, title: "Soundtracks"),
    ]
}

/// Apple's public charts.
nonisolated struct ChartsAPI: Sendable {
    var api = ITunesAPI.shared

    /// The most-played albums on Apple Music.
    func mostPlayed() async throws -> [ITunesResult] {
        try await mostPlayedFeed().map(\.album)
    }

    /// What people play in a genre, then the genre's best sellers.
    func top(in genre: Genre) async throws -> [ITunesResult] {
        async let played = try? mostPlayedFeed()
        async let sold = bestSellers(in: genre)
        let fromPlayed = (await played ?? []).filter { $0.genreIds.contains(genre.id) }.map(\.album)
        let fromSold: [ITunesResult]
        do { fromSold = try await sold } catch { if fromPlayed.isEmpty { throw error }; fromSold = [] }

        var seen = Set<String>()
        return (fromPlayed + fromSold).filter {
            seen.insert(SearchText.tokens("\($0.artistName ?? "") \(SearchText.baseTitle($0.collectionName ?? ""))").joined(separator: " ")).inserted
        }
    }

    // MARK: Feeds

    private struct PlayedFeed: Decodable {
        struct Feed: Decodable { let results: [Entry] }
        struct Entry: Decodable {
            struct EntryGenre: Decodable { let genreId: String? }
            let id: String
            let name: String
            let artistName: String
            let artistId: String?
            let artworkUrl100: String?
            let releaseDate: String?
            let contentAdvisoryRating: String?
            let genres: [EntryGenre]?
        }
        let feed: Feed
    }

    private func mostPlayedFeed() async throws -> [(album: ITunesResult, genreIds: Set<Int>)] {
        let url = URL(string: "https://rss.marketingtools.apple.com/api/v2/us/music/most-played/100/albums.json")!
        let feed = try decode(PlayedFeed.self, from: await api.fetch(url))
        return feed.feed.results.compactMap { entry in
            guard let id = Int(entry.id) else { return nil }
            var album = ITunesResult()
            album.wrapperType = "collection"
            album.collectionId = id
            album.collectionName = entry.name
            album.artistName = entry.artistName
            album.artistId = entry.artistId.flatMap(Int.init)
            album.artworkUrl100 = entry.artworkUrl100
            album.releaseDate = entry.releaseDate
            album.collectionExplicitness = entry.contentAdvisoryRating == "Explict" || entry.contentAdvisoryRating == "Explicit" ? "explicit" : nil
            return (album, Set((entry.genres ?? []).compactMap { $0.genreId.flatMap(Int.init) }))
        }
    }

    private struct SoldFeed: Decodable {
        struct Feed: Decodable { let entry: [Entry]? }
        struct Label: Decodable { let label: String }
        struct Identifier: Decodable {
            struct Attributes: Decodable {
                let id: String
                enum CodingKeys: String, CodingKey { case id = "im:id" }
            }
            let attributes: Attributes
        }
        struct Artist: Decodable {
            struct Attributes: Decodable { let href: String }
            let label: String
            let attributes: Attributes?
        }
        struct Entry: Decodable {
            let id: Identifier
            let name: Label
            let artist: Artist
            let images: [Label]
            let releaseDate: Label?
            enum CodingKeys: String, CodingKey {
                case id, name = "im:name", artist = "im:artist", images = "im:image", releaseDate = "im:releaseDate"
            }
        }
        let feed: Feed
    }

    private func bestSellers(in genre: Genre) async throws -> [ITunesResult] {
        let url = URL(string: "https://itunes.apple.com/us/rss/topalbums/limit=50/genre=\(genre.id)/json")!
        let feed = try decode(SoldFeed.self, from: await api.fetch(url))
        return (feed.feed.entry ?? []).compactMap { entry in
            guard let id = Int(entry.id.attributes.id) else { return nil }
            var album = ITunesResult()
            album.wrapperType = "collection"
            album.collectionId = id
            album.collectionName = entry.name.label
            album.artistName = entry.artist.label
            album.artistId = entry.artist.attributes.flatMap { URL(string: $0.href)?.lastPathComponent }
                .flatMap { Int($0.replacingOccurrences(of: "id", with: "")) }
            // Match the "100x100bb" form the rest of the app resizes.
            album.artworkUrl100 = entry.images.last?.label.replacing(#/\d+x\d+bb/#, with: "100x100bb")
            album.releaseDate = entry.releaseDate.map { String($0.label.prefix(10)) }
            return album
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw CatalogError.unavailable }
    }
}
