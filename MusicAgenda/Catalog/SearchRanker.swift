import Foundation

nonisolated struct ArtistHit: Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    var artworkUrl: String?
}

nonisolated struct AlbumHit: Identifiable, Hashable, Sendable {
    var album: ITunesResult
    /// Other releases of the same album: deluxe, remastered, clean.
    var editions: [ITunesResult] = []
    var id: Int { album.collectionId ?? 0 }

    /// Leads with the edition that's in the library, if there is one, so it shows as saved and opens your copy.
    func leading(withSaved savedIds: Set<String>) -> AlbumHit {
        guard !savedIds.contains(String(id)), let index = editions.firstIndex(where: { savedIds.contains(String($0.collectionId ?? 0)) }) else { return self }
        var others = editions
        let mine = others.remove(at: index)
        return AlbumHit(album: mine, editions: [album] + others)
    }
}

nonisolated struct SongHit: Identifiable, Hashable, Sendable {
    let song: ITunesResult
    var id: Int { song.trackId ?? 0 }
}

nonisolated enum TopHit: Hashable, Sendable {
    case artist(ArtistHit)
    case album(AlbumHit)

    func leading(withSaved savedIds: Set<String>) -> TopHit {
        if case .album(let hit) = self { .album(hit.leading(withSaved: savedIds)) } else { self }
    }
}

nonisolated struct SearchResults: Equatable, Sendable {
    var top: TopHit?
    var artists: [ArtistHit] = []
    var albums: [AlbumHit] = []
    var singles: [AlbumHit] = []
    var songs: [SongHit] = []

    var isEmpty: Bool { top == nil && artists.isEmpty && albums.isEmpty && singles.isEmpty && songs.isEmpty }
}

/// What Apple returned for one query, before any judgement about it.
nonisolated struct SearchCandidates: Sendable {
    var albums: [ITunesResult] = []
    var artists: [ITunesResult] = []
    var songs: [ITunesResult] = []
    var discography: [ITunesResult] = []
}

/// Turns Apple's loosely ordered matches into an ordering that follows what was typed.
nonisolated struct SearchRanker {
    let query: [String]

    init(query: String) {
        self.query = SearchText.significantTokens(query)
    }

    // MARK: Matching

    /// How a query lines up with a name. `queryShare` is how much of the query the name explains;
    /// `nameShare` is how much of the name was typed.
    struct Match {
        var queryShare = 0.0
        var nameShare = 0.0
        var explained: [Double] = []
        var isExact: Bool { queryShare > 0.98 && nameShare > 0.98 }
    }

    func match(_ name: String) -> Match {
        let words = SearchText.significantTokens(name)
        guard !query.isEmpty, !words.isEmpty else { return Match(explained: query.map { _ in 0 }) }
        let explained = query.map { typed in words.map { SearchText.similarity(typed: typed, actual: $0) }.max() ?? 0 }
        let covered = words.map { word in query.map { SearchText.similarity(typed: $0, actual: word) }.max() ?? 0 }
        var match = Match(queryShare: average(explained), nameShare: average(covered), explained: explained)
        // "igloo" typed as one word should still find "Ig Loo", and the reverse.
        if match.queryShare < 0.98, query.joined() == words.joined() {
            match = Match(queryShare: 1, nameShare: 1, explained: query.map { _ in 1 })
        }
        return match
    }

    private func average(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }

    // MARK: Artists

    /// Artists worth showing, best first. Also considers artists behind matching albums and songs,
    /// because Apple's artist search fails once the query includes an album title.
    func rankArtists(_ candidates: SearchCandidates) -> [(artist: ArtistHit, score: Double, match: Match)] {
        struct Evidence { var name: String; var listing: Int?; var appearances = 0.0 }
        var found: [Int: Evidence] = [:]
        for (index, artist) in candidates.artists.enumerated() {
            guard let id = artist.artistId, let name = artist.artistName, found[id]?.listing == nil else { continue }
            found[id] = Evidence(name: name, listing: index)
        }
        for list in [candidates.albums, candidates.songs] {
            for (index, item) in list.enumerated() {
                guard let id = item.artistId, let name = item.artistName else { continue }
                found[id, default: Evidence(name: name)].appearances += index < 10 ? 2 : 1
            }
        }
        // "The Weeknd, Kendrick Lamar" is a joint credit, not an artist. "Tyler, The Creator" is listed, so it stays.
        let listed = Set(found.values.filter { $0.listing != nil }.map { SearchText.tokens($0.name).joined(separator: " ") })
        func isJointCredit(_ evidence: Evidence) -> Bool {
            guard evidence.listing == nil, evidence.name.contains(", ") || evidence.name.contains(" & ") else { return false }
            let name = SearchText.tokens(evidence.name).joined(separator: " ")
            return listed.contains { name != $0 && name.contains($0) }
        }
        return found.compactMap { id, evidence in
            guard !isJointCredit(evidence) else { return nil }
            let match = match(evidence.name)
            // Without this, "tyler the creator igor" would offer every artist called Tyler.
            guard match.nameShare > 0.45, match.queryShare > 0.3 else { return nil }
            guard match.queryShare > 0.8 || match.nameShare > 0.8 else { return nil }
            let listing = evidence.listing.map { max(0, 20 - Double($0) * 4) } ?? 0
            let score = match.queryShare * 60 + match.nameShare * 25 + listing + min(evidence.appearances, 30)
            return (ArtistHit(id: id, name: evidence.name), score, match)
        }
        .sorted { ($0.score, $1.artist.id) > ($1.score, $0.artist.id) }
    }

    /// The artist whose full catalog is worth fetching for this query.
    func primaryArtistId(_ candidates: SearchCandidates) -> Int? {
        guard let lead = rankArtists(candidates).first(where: { $0.score > 75 }) else { return nil }
        if let album = famousAlbum(candidates), album.artistId != lead.artist.id { return nil }
        return lead.artist.id
    }

    /// An album with exactly this title whose songs dominate the results. "gnx" means Kendrick Lamar's
    /// album, even though there are small artists by that name.
    private func famousAlbum(_ candidates: SearchCandidates) -> ITunesResult? {
        let hits = songHits(candidates)
        return candidates.albums.prefix(5).first { album in
            (hits[album.collectionId ?? 0] ?? 0) >= 4 && match(SearchText.baseTitle(album.collectionName ?? "")).isExact
        }
    }

    /// How strongly the song results point at each album.
    private func songHits(_ candidates: SearchCandidates) -> [Int: Double] {
        var hits: [Int: Double] = [:]
        for (index, song) in candidates.songs.enumerated() {
            if let id = song.collectionId { hits[id, default: 0] += index < 10 ? 1.5 : 0.5 }
        }
        return hits
    }

    // MARK: Albums

    private static let imitationWords: Set<String> = [
        "karaoke", "tribute", "lullaby", "lullabies", "instrumental", "instrumentals", "cover", "covers",
        "renditions", "originally", "8bit", "orchestral",
    ]

    private func albumScore(_ album: ITunesResult, position: Int?, songHits: Double, primaryArtist: Int?) -> Double? {
        let title = match(SearchText.baseTitle(album.collectionName ?? ""))
        let artist = match(album.artistName ?? "")
        let combined = average(zip(title.explained, artist.explained).map(max))
        let byPrimary = album.artistId != nil && album.artistId == primaryArtist

        guard combined > 0.6 || songHits >= 2 && combined > 0.4 else { return nil }

        var score = combined * 100
        score += title.nameShare * title.queryShare * 45
        if title.isExact { score += 25 }
        // The query names both the album and its artist.
        if combined > 0.85, title.nameShare > 0.85, title.queryShare < 0.98, artist.nameShare > 0.6 { score += 60 }
        if byPrimary { score += 40 }
        score += artist.nameShare * 15
        score += position.map { max(0, 20 - Double($0)) } ?? 0
        score += min(songHits * 5, 35)

        let words = Set(SearchText.tokens((album.collectionName ?? "") + " " + (album.artistName ?? "")))
        if !words.isDisjoint(with: Self.imitationWords.subtracting(query)) { score -= 70 }
        return score
    }

    private func editionKey(_ album: ITunesResult) -> String {
        let title = SearchText.tokens(SearchText.baseTitle(album.collectionName ?? "")).joined(separator: " ")
        return "\(album.artistId ?? 0)|\(title)|\(album.releaseKind.rawValue)"
    }

    /// Folds deluxe, remastered and clean copies into one entry, keeping the order of first appearance.
    func groupEditions(_ albums: [ITunesResult]) -> [AlbumHit] {
        var groups: [String: [ITunesResult]] = [:]
        var order: [String] = []
        for album in albums {
            let key = editionKey(album)
            if groups[key] == nil { order.append(key) }
            if groups[key]?.contains(where: { $0.collectionId == album.collectionId }) != true { groups[key, default: []].append(album) }
        }
        return order.compactMap { key in
            // The plain title is the standard release; prefer its explicit copy over a clean one.
            let sorted = groups[key]!.enumerated().sorted { a, b in
                let lengthA = a.element.collectionName?.count ?? 0, lengthB = b.element.collectionName?.count ?? 0
                if lengthA != lengthB { return lengthA < lengthB }
                if a.element.isExplicit != b.element.isExplicit { return a.element.isExplicit }
                return a.offset < b.offset
            }.map(\.element)
            return sorted.first.map { AlbumHit(album: $0, editions: Array(sorted.dropFirst())) }
        }
    }

    // MARK: Everything

    func rank(_ candidates: SearchCandidates) -> SearchResults {
        guard !query.isEmpty else { return SearchResults() }
        let artists = rankArtists(candidates)
        let primary = primaryArtistId(candidates)

        let songHits = songHits(candidates)
        var pool: [Int: (album: ITunesResult, position: Int?)] = [:]
        for (index, album) in candidates.albums.enumerated() {
            if let id = album.collectionId, pool[id] == nil { pool[id] = (album, index) }
        }
        for album in candidates.discography + candidates.songs.compactMap(\.parentAlbum) {
            if let id = album.collectionId, pool[id] == nil { pool[id] = (album, nil) }
        }

        let scored = pool.compactMap { id, entry in
            albumScore(entry.album, position: entry.position, songHits: songHits[id] ?? 0, primaryArtist: primary)
                .map { (album: entry.album, score: $0) }
        }.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return ($0.album.releaseDate ?? "", $0.album.collectionId ?? 0) > ($1.album.releaseDate ?? "", $1.album.collectionId ?? 0)
        }
        let scores = Dictionary(scored.map { ($0.album.collectionId ?? 0, $0.score) }, uniquingKeysWith: max)
        let hits = groupEditions(scored.map(\.album))
        func best(_ hit: AlbumHit) -> Double { ([hit.album] + hit.editions).compactMap { scores[$0.collectionId ?? 0] }.max() ?? 0 }

        var results = SearchResults()
        results.albums = hits.filter { $0.album.releaseKind == .album }
        results.singles = hits.filter { $0.album.releaseKind != .album }

        // Apple has many empty duplicate artist entries; one per name is enough.
        var names = Set<String>()
        results.artists = artists.filter { names.insert(SearchText.tokens($0.artist.name).joined()).inserted }
            .prefix(8).map { entry in
                var artist = entry.artist
                artist.artworkUrl = hits.first { $0.album.artistId == artist.id }?.album.artworkUrl100
                return artist
            }

        results.songs = rankSongs(candidates.songs, primaryArtist: primary)

        // An artist wins only when the query is their name and nothing more, and the results are mostly theirs.
        let bestAlbum = results.albums.first
        if let lead = artists.first, primary == lead.artist.id, lead.match.queryShare > 0.8, lead.score > (bestAlbum?.album.artistId == lead.artist.id ? 90 : 115),
           let artist = results.artists.first(where: { $0.id == lead.artist.id }) {
            results.top = .artist(artist)
        } else if let bestAlbum {
            let single = results.singles.first
            results.top = .album(single.map { best($0) > best(bestAlbum) + 40 ? $0 : bestAlbum } ?? bestAlbum)
        } else if let single = results.singles.first {
            results.top = .album(single)
        } else if let artist = results.artists.first {
            results.top = .artist(artist)
        }
        return results
    }

    private func rankSongs(_ songs: [ITunesResult], primaryArtist: Int?) -> [SongHit] {
        var seen = Set<String>()
        return songs.enumerated().compactMap { index, song -> (SongHit, Double)? in
            guard song.trackId != nil, song.collectionId != nil else { return nil }
            let title = match(SearchText.baseTitle(song.trackName ?? ""))
            let artist = match(song.artistName ?? ""), album = match(song.collectionName ?? "")
            let combined = average(zip(zip(title.explained, artist.explained).map(max), album.explained).map(max))
            guard combined > 0.6 else { return nil }
            var score = combined * 60 + title.nameShare * title.queryShare * 40 + max(0, 40 - Double(index))
            if song.artistId == primaryArtist { score += 55 }
            let words = Set(SearchText.tokens("\(song.trackName ?? "") \(song.collectionName ?? "") \(song.artistName ?? "")"))
            if !words.isDisjoint(with: Self.imitationWords.subtracting(query)) { score -= 60 }
            return (SongHit(song: song), score)
        }
        .sorted { $0.1 > $1.1 }
        .filter { hit, _ in
            let title = SearchText.tokens(SearchText.baseTitle(hit.song.trackName ?? "")).joined(separator: " ")
            let artist = SearchText.tokens(hit.song.artistName ?? "").joined(separator: " ")
            return seen.insert("\(title)|\(artist)").inserted
        }
        .map(\.0)
    }
}
