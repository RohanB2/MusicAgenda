import Foundation
import Observation

enum AppSection: Hashable {
    case home, search
    case library(AlbumStatus)
}

enum Route: Hashable {
    /// An album by id. Shows the library copy when there is one, otherwise the catalog entry.
    case album(id: String, catalog: ITunesResult?, highlight: String? = nil)
    case artist(id: Int, name: String)
    case genre(Genre)
    case likedTracks
    case listeningTime

    static func catalog(_ album: ITunesResult, highlight: Int? = nil) -> Route {
        .album(id: String(album.collectionId ?? 0), catalog: album, highlight: highlight.map(String.init))
    }

    static func saved(_ album: Album) -> Route { .album(id: album.id, catalog: nil) }
}

@Observable
final class Router {
    var section: AppSection = .home
    var paths: [AppSection: [Route]] = [:]
    /// Bumped by the Find command to move the cursor into the search field.
    var focusSearch = 0

    /// The phone has one Library tab with one history; the Mac has a history per sidebar item.
    private func key(_ section: AppSection) -> AppSection {
        #if os(iOS)
        if case .library = section { return .library(.agenda) }
        #endif
        return section
    }

    subscript(section: AppSection) -> [Route] {
        get { paths[key(section)] ?? [] }
        set { paths[key(section)] = newValue }
    }

    func push(_ route: Route) { self[section].append(route) }

    func show(_ section: AppSection) { self.section = section }

    /// Handles `musicagenda://album/<id>` from the widget.
    func open(_ url: URL, library: Library) {
        guard url.scheme == "musicagenda", url.host() == "album", let album = library.album(id: url.lastPathComponent) else { return }
        let target = AppSection.library(album.status)
        section = target
        self[target] = [.saved(album)]
    }
}
