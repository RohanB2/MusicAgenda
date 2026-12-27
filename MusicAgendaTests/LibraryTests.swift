import Network
import SwiftData
import XCTest
@testable import Music_Agenda

@MainActor
final class LibraryTests: XCTestCase {
    private func makeLibrary(_ id: String = "1", tracks: Int = 3, added: Date = Date(timeIntervalSince1970: 1000)) throws -> (Library, Album) {
        let library = Library(container: try LibraryStore.makeInMemoryContainer())
        let album = Album(id: id, title: "Album", artist: "Artist", dateAdded: added)
        library.context.insert(album)
        for n in 1...tracks {
            let track = Track(id: "\(id)-\(n)", title: "Track \(n)", trackNumber: n)
            library.context.insert(track)
            track.album = album
        }
        try library.context.save()
        return (library, album)
    }

    private func track(_ n: Int, _ library: Library) throws -> Track { try XCTUnwrap(library.album(id: "1")?.sortedTracks[n - 1]) }

    // MARK: Status

    func testStatusAndCompletion() throws {
        let (library, album) = try makeLibrary()
        XCTAssertEqual(album.status, .agenda)
        XCTAssertFalse(library.setListened(true, for: album.sortedTracks[0]))
        XCTAssertEqual(album.status, .inProgress)
        XCTAssertFalse(library.setListened(true, for: album.sortedTracks[1]))
        XCTAssertTrue(library.setListened(true, for: album.sortedTracks[2]))
        XCTAssertEqual(album.status, .completed)
        XCTAssertNotNil(album.completedAt)
    }

    func testAlbumWithoutTracksIsRefused() async throws {
        let library = Library(container: try LibraryStore.makeInMemoryContainer())
        let api = ITunesAPI { (Data(#"{"results":[]}"#.utf8), HTTPURLResponse(url: $0, statusCode: 200, httpVersion: nil, headerFields: nil)!) }
        var result = ITunesResult()
        result.collectionId = 5
        do { try await library.add(result, api: api); XCTFail("Should have thrown") } catch { XCTAssertTrue(error is Library.AddError) }
        XCTAssertNil(library.album(id: "5"))
    }

    // MARK: Merging

    func testEditsToDifferentThingsBothSurvive() throws {
        let (mac, macAlbum) = try makeLibrary(), (phone, phoneAlbum) = try makeLibrary()
        phone.setListened(true, for: phoneAlbum.sortedTracks[0])
        mac.setNote("great intro", for: macAlbum.sortedTracks[0])
        mac.setRating(4, for: macAlbum)

        try mac.merge(phone.snapshot())
        try phone.merge(mac.snapshot())
        XCTAssertEqual(try mac.snapshot(), try phone.snapshot())
        XCTAssertTrue(try track(1, mac).isListened)
        XCTAssertEqual(try track(1, phone).note, "great intro")
        XCTAssertEqual(phone.album(id: "1")?.rating, 4)
    }

    func testNewestChangeWinsIncludingUnchecking() throws {
        let (mac, _) = try makeLibrary(), (phone, _) = try makeLibrary()
        mac.setListened(true, for: try track(1, mac))
        try phone.merge(mac.snapshot())
        phone.setListened(false, for: try track(1, phone))
        try mac.merge(phone.snapshot())
        XCTAssertFalse(try track(1, mac).isListened)
    }

    func testRemovalCarriesOverAndReaddingStartsFresh() throws {
        let (mac, album) = try makeLibrary(), (phone, _) = try makeLibrary()
        phone.setListened(true, for: try track(1, phone))
        mac.remove(album)
        try phone.merge(mac.snapshot())
        XCTAssertNil(phone.album(id: "1"))
        try mac.merge(phone.snapshot())
        XCTAssertNil(mac.album(id: "1"), "The other device must not bring it back")

        let again = Album(id: "1", title: "Album", artist: "Artist", dateAdded: .now)
        mac.context.insert(again)
        try mac.context.save()
        try phone.merge(mac.snapshot())
        XCTAssertNotNil(phone.album(id: "1"))
    }

    func testMergeIsOrderIndependentAndRepeatable() {
        var random = SystemRandomNumberGenerator()
        func date() -> Date? { Bool.random() ? Date(timeIntervalSince1970: Double(Int.random(in: 1...4, using: &random))) : nil }
        func snapshot() -> LibrarySnapshot {
            let albums = (1...3).filter { _ in Bool.random() }.map { id in
                AlbumRecord(id: "\(id)", title: ["A", "B"].randomElement()!, artist: "X", isExplicit: false, dateAdded: date() ?? .distantPast,
                            rating: .init(value: [nil, 1, 5].randomElement()!, changedAt: date()), review: .init(value: [nil, "x", "y"].randomElement()!, changedAt: date()),
                            queuePosition: .init(value: [nil, 0, 2].randomElement()!, changedAt: date()),
                            tracks: (1...2).filter { _ in Bool.random() }.map { t in
                                TrackRecord(id: "\(id)-\(t)", title: "T", trackNumber: t, discNumber: 1, isExplicit: false, playlistTags: [],
                                            listened: .init(value: .random(), changedAt: date()), liked: .init(value: .random(), changedAt: date()),
                                            note: .init(value: [nil, "n", "m"].randomElement()!, changedAt: date()))
                            })
            }
            return LibrarySnapshot(albums: albums, deletions: Bool.random() ? ["1": date() ?? .distantPast] : [:])
        }
        for _ in 0..<2000 {
            let (a, b) = (snapshot(), snapshot())
            let merged = LibraryMerge.merge(a, b)
            XCTAssertEqual(merged, LibraryMerge.merge(b, a))
            XCTAssertEqual(merged, LibraryMerge.merge(merged, a))
            XCTAssertEqual(merged, LibraryMerge.merge(merged, b))
        }
    }

    func testMergeMetadataTieBreaksAreOrderIndependent() {
        let baseDate = Date(timeIntervalSince1970: 1000)
        let trackA = TrackRecord(id: "1-1", title: "T", trackNumber: 1, discNumber: 1, trackTimeMillis: 100_000, isExplicit: false,
                                 playlistTags: [], listened: .init(value: false), liked: .init(value: false), note: .init(value: nil))
        let trackB = TrackRecord(id: "1-1", title: "T", trackNumber: 1, discNumber: 2, trackTimeMillis: 200_000, isExplicit: true,
                                 playlistTags: [], listened: .init(value: false), liked: .init(value: false), note: .init(value: nil))
        let a = AlbumRecord(id: "1", title: "Same", artist: "Artist A", artistId: 10, artworkUrlString: "url",
                            releaseDateString: "2020-01-01", totalTimeMillis: 100_000, discCount: 1, isExplicit: false,
                            genre: "Pop", dateAdded: baseDate, rating: .init(value: nil), review: .init(value: nil),
                            queuePosition: .init(value: nil), tracks: [trackA])
        let b = AlbumRecord(id: "1", title: "Same", artist: "Artist B", artistId: 20, artworkUrlString: "url",
                            releaseDateString: "2021-01-01", totalTimeMillis: 200_000, discCount: 2, isExplicit: true,
                            genre: "Rock", dateAdded: baseDate, rating: .init(value: nil), review: .init(value: nil),
                            queuePosition: .init(value: nil), tracks: [trackB])
        XCTAssertEqual(LibraryMerge.merge(a, b), LibraryMerge.merge(b, a))
    }

    func testBackupRoundTripBringsBackRemovedAlbum() throws {
        let (library, album) = try makeLibrary()
        library.setRating(5, for: album)
        library.setReview("Loved it", for: album)
        let backup = try library.exportBackup()
        library.remove(album)
        XCTAssertNil(library.album(id: "1"))
        XCTAssertEqual(try library.restoreBackup(backup), 1)
        XCTAssertEqual(library.album(id: "1")?.rating, 5)
        XCTAssertEqual(library.album(id: "1")?.review, "Loved it")
        XCTAssertEqual(library.album(id: "1")?.tracks.count, 3)
    }

    // MARK: The widget

    /// The widget saves through its own container; the open app has to notice and keep its own edits.
    func testChangeFromAnotherContainerIsPickedUp() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).sqlite")
        let library = Library(container: try LibraryStore.makeContainer(at: url))
        let album = Album(id: "1", title: "Album", artist: "Artist")
        library.context.insert(album)
        for n in 1...3 {
            let track = Track(id: "\(n)", title: "T\(n)", trackNumber: n)
            library.context.insert(track)
            track.album = album
        }
        try library.context.save()
        library.setListened(true, for: album.sortedTracks[0])

        let widget = ModelContext(try LibraryStore.makeContainer(at: url))
        let second = try XCTUnwrap(widget.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.id == "2" })).first)
        second.isListened = true
        second.listenedChangedAt = .now
        try widget.save()

        library.refreshFromDisk()
        XCTAssertNil(library.problem)
        XCTAssertEqual(album.listenedCount, 2)
        library.setNote("after", for: album.sortedTracks[1]) // The same row the widget wrote.
        XCTAssertNil(library.problem)

        let check = ModelContext(try LibraryStore.makeContainer(at: url))
        let saved = try LibrarySnapshot(context: check).albums[0].tracks
        XCTAssertEqual(saved.map(\.listened.value), [true, true, false])
        XCTAssertEqual(saved[1].note.value, "after")
    }

    // MARK: Sync connection

    private func exchange(serverKey: Data, clientKey: Data) async throws -> (received: LibrarySnapshot?, error: NWError?) {
        let listener = try NWListener(using: SyncSecurity.parameters(key: serverKey))
        var server: SyncConnection?
        let port = try await withCheckedThrowingContinuation { (ready: CheckedContinuation<NWEndpoint.Port, Error>) in
            listener.newConnectionHandler = { raw in
                MainActor.assumeIsolated {
                    server = SyncConnection(raw)
                    server?.onEvent = { event in
                        if case .ready = event { server?.send(LibrarySnapshot(deletions: ["x": Date(timeIntervalSince1970: 1.123456789)])) }
                    }
                    server?.start()
                }
            }
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: listener.stateUpdateHandler = nil; ready.resume(returning: listener.port!)
                case .failed(let error): listener.stateUpdateHandler = nil; ready.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: .main)
        }
        defer { listener.cancel(); server?.close() }
        let client = SyncConnection(NWConnection(host: "127.0.0.1", port: port, using: SyncSecurity.parameters(key: clientKey)))
        return await withCheckedContinuation { done in
            client.onEvent = { event in
                switch event {
                case .received(let snapshot): client.onEvent = nil; client.close(); done.resume(returning: (snapshot, nil))
                case .closed(let error): done.resume(returning: (nil, error))
                default: break
                }
            }
            client.start()
        }
    }

    func testSyncWithMatchingCode() async throws {
        let key = await SyncSecurity.key(from: "ABCDE23456")
        let result = try await exchange(serverKey: key, clientKey: key)
        XCTAssertEqual(result.received?.deletions["x"], Date(timeIntervalSince1970: 1.123456789))
    }

    func testSyncRefusesWrongCode() async throws {
        let result = try await exchange(serverKey: await SyncSecurity.key(from: "ABCDE23456"), clientKey: await SyncSecurity.key(from: "ABCDE23457"))
        XCTAssertNil(result.received)
        guard case .tls = result.error else { return XCTFail("Expected a TLS error, got \(String(describing: result.error))") }
    }

    func testCodeFormatting() {
        let code = SyncSecurity.makeCode()
        XCTAssertEqual(code.count, SyncSecurity.codeLength)
        XCTAssertEqual(SyncSecurity.normalize(" " + SyncSecurity.display(code).lowercased()), code)
    }
}
