import XCTest
@testable import Music_Agenda

/// Ranking on recorded Apple responses, so these don't depend on the network or on today's catalog.
final class SearchTests: XCTestCase {
    private struct Fixture: Decodable {
        let query: String
        let albums, artists, songs, discography: [ITunesResult]
        let discographyArtistId: Int?
    }

    private func results(_ file: String) throws -> SearchResults {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: file, withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let ranker = SearchRanker(query: fixture.query)
        var candidates = SearchCandidates(albums: fixture.albums, artists: fixture.artists, songs: fixture.songs)
        if let id = ranker.primaryArtistId(candidates), id == fixture.discographyArtistId { candidates.discography = fixture.discography }
        return ranker.rank(candidates)
    }

    private func assertTopArtist(_ results: SearchResults, _ name: String, line: UInt = #line) {
        guard case .artist(let artist) = results.top else { return XCTFail("Top was \(String(describing: results.top))", line: line) }
        XCTAssertEqual(artist.name, name, line: line)
    }

    private func assertTopAlbum(_ results: SearchResults, _ title: String, _ artist: String, line: UInt = #line) {
        guard case .album(let hit) = results.top else { return XCTFail("Top was \(String(describing: results.top))", line: line) }
        XCTAssertTrue(hit.album.displayTitle.hasPrefix(title), hit.album.displayTitle, line: line)
        XCTAssertEqual(hit.album.artistName, artist, line: line)
    }

    func testFirstNameFindsTheArtistAndTheirAlbums() throws {
        let found = try results("kendrick")
        assertTopArtist(found, "Kendrick Lamar")
        XCTAssertTrue(found.albums.prefix(6).allSatisfy { $0.album.artistName?.contains("Kendrick Lamar") == true })
        XCTAssertEqual(found.songs.first?.song.artistName, "Kendrick Lamar")
    }

    func testMisspelledArtist() throws { assertTopArtist(try results("kendrik_lamar"), "Kendrick Lamar") }

    func testMissingThe() throws { assertTopArtist(try results("weeknd"), "The Weeknd") }

    func testArtistAndAlbumTogether() throws {
        // Apple's album search doesn't return IGOR for this at all.
        assertTopAlbum(try results("tyler_the_creator_igor"), "IGOR", "Tyler, The Creator")
    }

    func testFamousAlbumBeatsObscureArtist() throws { assertTopAlbum(try results("gnx"), "GNX", "Kendrick Lamar") }

    func testHalfTypedTitle() throws { assertTopAlbum(try results("to_pimp_a"), "To Pimp a Butterfly", "Kendrick Lamar") }

    func testTitleWithoutPunctuation() throws { assertTopAlbum(try results("good_kid_maad_city"), "good kid, m.A.A.d city", "Kendrick Lamar") }

    func testEditionsAreGrouped() throws {
        let found = try results("abbey_road")
        assertTopAlbum(found, "Abbey Road", "The Beatles")
        XCTAssertEqual(found.albums.filter { $0.album.artistName == "The Beatles" && $0.album.displayTitle.hasPrefix("Abbey Road") }.count, 1)
    }

    func testTextRules() {
        XCTAssertEqual(SearchText.tokens("A$AP Rocky"), ["asap", "rocky"])
        XCTAssertEqual(SearchText.tokens("Beyoncé & JAY-Z"), ["beyonce", "and", "jay", "z"])
        XCTAssertEqual(SearchText.baseTitle("Abbey Road (Super Deluxe Edition) [2019 Mix]"), "Abbey Road")
        XCTAssertEqual(SearchText.baseTitle("1989 (Taylor's Version) [Deluxe]"), "1989 (Taylor's Version)")
        XCTAssertGreaterThan(SearchText.similarity(typed: "kendirck", actual: "kendrick"), 0.6)
        XCTAssertEqual(SearchText.similarity(typed: "gnx", actual: "gnr"), 0)
    }

    func testSongDedupSeparatesTitleAndArtist() {
        var first = ITunesResult()
        first.trackId = 1; first.collectionId = 10; first.trackName = "Alpha Beta"; first.artistName = "Gamma"
        var second = ITunesResult()
        second.trackId = 2; second.collectionId = 20; second.trackName = "Alpha"; second.artistName = "Beta Gamma"
        let results = SearchRanker(query: "alpha beta gamma").rank(SearchCandidates(songs: [first, second]))
        XCTAssertEqual(Set(results.songs.map(\.id)), [1, 2])
    }

    // MARK: Request handling

    private func model(_ load: @escaping @Sendable (URL) async throws -> (Data, URLResponse)) -> SearchModel {
        SearchModel(engine: SearchEngine(api: ITunesAPI(load: load)), delay: .milliseconds(20))
    }

    nonisolated private static func albums(named name: String) -> Data {
        Data(#"{"results":[{"wrapperType":"collection","collectionId":\#(abs(name.hashValue % 100000)),"collectionName":"\#(name)","artistId":1,"artistName":"X"}]}"#.utf8)
    }

    @MainActor private func wait(for model: SearchModel, until done: (SearchModel) -> Bool) async throws {
        for _ in 0..<200 where !done(model) { try await Task.sleep(for: .milliseconds(20)) }
    }

    @MainActor func testSlowOldSearchCannotReplaceNewerOne() async throws {
        let model = model { url in
            let isOld = url.absoluteString.contains("oldquery")
            // Ignores cancellation, like a response already on its way.
            if isOld { await Task.detached { try? await Task.sleep(for: .milliseconds(400)) }.value }
            return (Self.albums(named: isOld ? "oldquery" : "newquery"), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        model.text = "oldquery"
        try await Task.sleep(for: .milliseconds(100))
        model.text = "newquery"
        try await wait(for: model) { $0.phase == .done }
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(model.searchedQuery, "newquery")
        XCTAssertEqual(model.results.albums.first?.album.collectionName, "newquery")
    }

    @MainActor func testErrorsAreDistinguished() async throws {
        let limited = model { ("".data(using: .utf8)!, HTTPURLResponse(url: $0, statusCode: 403, httpVersion: nil, headerFields: nil)!) }
        limited.text = "anything"
        try await wait(for: limited) { $0.phase == .failed(.rateLimited) }
        XCTAssertEqual(limited.phase, .failed(.rateLimited))

        let offline = model { _ in throw URLError(.notConnectedToInternet) }
        offline.text = "anything"
        try await wait(for: offline) { $0.phase == .failed(.offline) }
        XCTAssertEqual(offline.phase, .failed(.offline))
    }
}
