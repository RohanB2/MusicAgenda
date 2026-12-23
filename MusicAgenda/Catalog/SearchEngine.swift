import Foundation
import Observation

/// Runs one search: asks Apple for albums, artists and songs together, then adds the best artist's full catalog.
nonisolated struct SearchEngine: Sendable {
    var api = ITunesAPI.shared

    func search(_ query: String) async throws -> SearchResults {
        async let albums = attempt { try await api.search(query, entity: .album, limit: 50) }
        async let artists = attempt { try await api.search(query, entity: .musicArtist, limit: 10) }
        async let songs = attempt { try await api.search(query, entity: .song, limit: 50) }
        let responses = await (albums, artists, songs)
        try Task.checkCancellation()

        // One failed request shouldn't lose the others.
        var candidates = SearchCandidates()
        switch (responses.0, responses.2) {
        case (.failure(let error), .failure): throw error
        default:
            candidates.albums = (try? responses.0.get()) ?? []
            candidates.songs = (try? responses.2.get()) ?? []
            candidates.artists = (try? responses.1.get()) ?? []
        }

        let ranker = SearchRanker(query: query)
        if let artist = ranker.primaryArtistId(candidates) {
            candidates.discography = (try? await api.fetchAlbums(forArtistId: artist)) ?? []
            try Task.checkCancellation()
        }
        return ranker.rank(candidates)
    }

    private func attempt(_ work: @Sendable () async throws -> [ITunesResult]) async -> Result<[ITunesResult], Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }
}

/// Search-as-you-type state. Only the newest query can ever update the results.
@Observable
final class SearchModel {
    enum Phase: Equatable {
        case idle, searching, done
        case failed(CatalogError)
    }

    var text = "" { didSet { if text != oldValue { textChanged() } } }
    private(set) var phase: Phase = .idle
    private(set) var results = SearchResults()
    private(set) var searchedQuery = ""
    private(set) var recent: [String] = UserDefaults.standard.stringArray(forKey: "recentSearches") ?? []

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let engine: SearchEngine
    @ObservationIgnored private let delay: Duration

    init(engine: SearchEngine = SearchEngine(), delay: Duration = .milliseconds(400)) {
        self.engine = engine
        self.delay = delay
    }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func textChanged() {
        guard query != searchedQuery || phase != .done else { return }
        guard query.count >= 2 else {
            task?.cancel()
            phase = .idle
            results = SearchResults()
            searchedQuery = ""
            return
        }
        start(after: delay)
    }

    /// Return key, or a retry: search now, without the typing pause.
    func submit() {
        guard !query.isEmpty else { return }
        remember(query)
        if phase != .done || searchedQuery != query { start(after: .zero) }
    }

    private func start(after delay: Duration) {
        task?.cancel()
        let query = query
        phase = .searching
        task = Task { [engine] in
            do {
                try await Task.sleep(for: delay)
                let found = try await engine.search(query)
                guard !Task.isCancelled else { return }
                results = found
                searchedQuery = query
                phase = .done
            } catch is CancellationError {
                // A newer search has taken over.
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error as? CatalogError ?? .unavailable)
            }
        }
    }

    // MARK: Recent searches

    /// Called when a result is opened, so half-typed text never lands in the list.
    func rememberCurrent() { if !query.isEmpty { remember(query) } }

    private func remember(_ query: String) {
        recent.removeAll { $0.caseInsensitiveCompare(query) == .orderedSame }
        recent.insert(query, at: 0)
        recent = Array(recent.prefix(8))
        UserDefaults.standard.set(recent, forKey: "recentSearches")
    }

    func clearRecent() {
        recent = []
        UserDefaults.standard.removeObject(forKey: "recentSearches")
    }
}
