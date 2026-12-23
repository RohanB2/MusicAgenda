import Foundation
import Network

/// One link to the other device. Messages are whole libraries, each prefixed with its length.
final class SyncConnection {
    enum Event {
        case ready
        case received(LibrarySnapshot)
        case incompatible
        case closed(NWError?)
    }

    private let connection: NWConnection
    var onEvent: ((Event) -> Void)?
    /// What the other device is known to have, so nothing is sent twice.
    var peerState: LibrarySnapshot?
    private(set) var isReady = false
    private var isClosed = false
    private static let maxMessage = 64 * 1024 * 1024

    init(_ connection: NWConnection) { self.connection = connection }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch state {
                case .ready:
                    self.isReady = true
                    self.onEvent?(.ready)
                    self.receiveLength()
                case .failed(let error): self.close(error)
                case .waiting(let error):
                    // A wrong code shows up here as a TLS error, and waiting won't fix it.
                    if case .tls = error { self.close(error) }
                case .cancelled: self.close(nil)
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    func close(_ error: NWError? = nil) {
        guard !isClosed else { return }
        isClosed = true
        isReady = false
        connection.cancel()
        onEvent?(.closed(error))
        onEvent = nil
    }

    func send(_ snapshot: LibrarySnapshot) {
        guard isReady, peerState != snapshot, let body = try? JSONEncoder().encode(snapshot) else { return }
        peerState = snapshot
        var message = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) }
        message.append(body)
        connection.send(content: message, completion: .contentProcessed { [weak self] error in
            if let error { MainActor.assumeIsolated { self?.close(error) } }
        })
    }

    private func receiveLength() {
        receive(4) { [weak self] data in
            let length = data.reduce(0) { $0 << 8 | Int($1) }
            guard let self, length > 0, length <= Self.maxMessage else { self?.close(); return }
            self.receive(length) { [weak self] body in
                guard let self else { return }
                if let snapshot = try? JSONDecoder().decode(LibrarySnapshot.self, from: body), snapshot.version == LibrarySnapshot.currentVersion {
                    let normalized = snapshot.normalized()
                    self.peerState = normalized
                    self.onEvent?(.received(normalized))
                    self.receiveLength()
                } else {
                    self.onEvent?(.incompatible)
                    self.close()
                }
            }
        }
    }

    private func receive(_ count: Int, then handle: @escaping (Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                if let data, data.count == count { handle(data) } else { self?.close(error) }
            }
        }
    }
}
