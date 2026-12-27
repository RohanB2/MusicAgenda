import Foundation
import Network
import Observation
#if os(iOS)
import UIKit
#endif

/// Keeps the Mac and iPhone libraries the same while both apps are open nearby.
/// The Mac advertises itself and shows a code; the iPhone looks for it and connects.
@Observable
final class SyncService {
    enum Status: Equatable {
        case off, looking, connected
        case problem(String)
    }

    static let serviceType = "_musicagenda._tcp"
    private static let keyAccount = "key", codeAccount = "code"

    private(set) var status: Status = .off
    private(set) var lastSynced = UserDefaults.standard.object(forKey: "lastSynced") as? Date
    /// The code to type on the iPhone. Mac only.
    private(set) var code: String?
    private(set) var isEnabled: Bool

    @ObservationIgnored private let library: Library
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var connections: [SyncConnection] = []
    @ObservationIgnored private var nearby: [NWEndpoint] = []
    @ObservationIgnored private var refused: Set<NWEndpoint> = []
    @ObservationIgnored private var key: Data?
    @ObservationIgnored private var broadcastTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var advertisingTask: Task<Void, Never>?
    @ObservationIgnored private var startTask: Task<Void, Never>?

    init(library: Library) {
        self.library = library
        isEnabled = UserDefaults.standard.bool(forKey: "syncEnabled")
        library.onLocalChange = { [weak self] in self?.localChange() }
    }

    // MARK: Turning on and off

    /// Mac: start offering sync, creating a code the first time.
    func enableHosting() {
        setEnabled(true)
        start()
    }

    /// iPhone: remember the Mac's code and connect.
    func pair(code: String) async -> Bool {
        let code = SyncSecurity.normalize(code)
        guard code.count == SyncSecurity.codeLength else { return false }
        stop()
        let derived = await SyncSecurity.key(from: code)
        guard SyncSecurity.store(derived, as: Self.keyAccount) else {
            status = .problem("The code couldn't be saved in the keychain.")
            return false
        }
        key = derived
        setEnabled(true)
        start()
        return true
    }

    /// Stops syncing and forgets the pairing. The library stays.
    func disable() {
        stop()
        setEnabled(false)
        key = nil
        code = nil
        SyncSecurity.store(nil, as: Self.keyAccount)
        SyncSecurity.store(nil, as: Self.codeAccount)
    }

    private func setEnabled(_ value: Bool) {
        isEnabled = value
        UserDefaults.standard.set(value, forKey: "syncEnabled")
    }

    func start() {
        guard isEnabled, status == .off || isProblem, startTask == nil else { return }
        listener?.cancel(); listener = nil
        browser?.cancel(); browser = nil
        status = .looking
        refused = []
        startTask = Task {
            defer { startTask = nil }
            #if DEBUG
            // Lets two test copies pair without typing or touching the keychain: -syncCode ABCDE23456
            if let test = UserDefaults.standard.string(forKey: "syncCode") {
                key = await SyncSecurity.key(from: SyncSecurity.normalize(test))
            }
            #endif
            if key == nil { await loadKey() }
            guard !Task.isCancelled else { return }
            guard let key else { status = .problem("Enter the code from your Mac again."); return }
            #if os(macOS)
            listen(key)
            #else
            browse(key)
            #endif
        }
    }

    private func loadKey() async {
        #if os(macOS)
        if code == nil {
            if let stored = SyncSecurity.load(Self.codeAccount) {
                code = String(decoding: stored, as: UTF8.self)
            } else {
                let new = SyncSecurity.makeCode()
                SyncSecurity.store(Data(new.utf8), as: Self.codeAccount)
                code = new
            }
        }
        if let code { key = await SyncSecurity.key(from: code) }
        #else
        key = SyncSecurity.load(Self.keyAccount)
        #endif
    }

    func stop() {
        startTask?.cancel(); startTask = nil
        retryTask?.cancel(); retryTask = nil
        broadcastTask?.cancel()
        advertisingTask?.cancel()
        listener?.cancel(); listener = nil
        browser?.cancel(); browser = nil
        let open = connections
        connections = []
        nearby = []
        for connection in open { connection.onEvent = nil; connection.close() }
        status = .off
    }

    /// The Sync Now button.
    func syncNow() {
        if status == .connected { broadcast(force: true) } else { stop(); start() }
    }

    private var isProblem: Bool { if case .problem = status { true } else { false } }

    // MARK: Finding each other

    private static var deviceName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }

    private func listen(_ key: Data) {
        do {
            let listener = try NWListener(using: SyncSecurity.parameters(key: key), on: Self.testPort ?? .any)
            if Self.testPort == nil {
                listener.service = NWListener.Service(name: Self.deviceName, type: Self.serviceType)
                watchAdvertising(listener)
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.adopt(connection, endpoint: nil) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.handle(networkError: state.error, isFatal: state.isFailed) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            status = .problem("Sync couldn't start. \(error.localizedDescription)")
        }
    }

    /// The listener reports itself ready even when macOS won't let it advertise, so check that it really is visible.
    private func watchAdvertising(_ listener: NWListener) {
        advertisingTask?.cancel()
        advertisingTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, status == .looking else { return }
            status = .problem(Self.permissionMessage)
        }
        listener.serviceRegistrationUpdateHandler = { [weak self] change in
            MainActor.assumeIsolated {
                guard let self, case .add = change else { return }
                self.advertisingTask?.cancel()
                if self.isProblem { self.status = .looking }
            }
        }
    }

    /// Lets two test copies on one Mac connect over loopback, without discovery: -syncPort 54999
    private static var testPort: NWEndpoint.Port? {
        #if DEBUG
        UInt16(exactly: UserDefaults.standard.integer(forKey: "syncPort")).flatMap { $0 == 0 ? nil : NWEndpoint.Port(rawValue: $0) }
        #else
        nil
        #endif
    }

    private func browse(_ key: Data) {
        if let port = Self.testPort {
            nearby = [.hostPort(host: "127.0.0.1", port: port)]
            connectIfNeeded()
            return
        }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.nearby = results.map(\.endpoint)
                self.connectIfNeeded()
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.handle(networkError: state.error, isFatal: state.isFailed) }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func handle(networkError: NWError?, isFatal: Bool) {
        guard let networkError else { return }
        if case .dns(let code) = networkError, code == -65570 { // Policy denied
            status = .problem(Self.permissionMessage)
        } else if isFatal {
            stop()
            status = .problem("The network connection was interrupted.")
            retrySoon()
        }
    }

    private static var permissionMessage: String {
        #if os(macOS)
        "Allow Music Agenda in System Settings → Privacy & Security → Local Network, then choose Sync Now."
        #else
        "Allow Music Agenda in Settings → Privacy & Security → Local Network, then choose Sync Now."
        #endif
    }

    private func connectIfNeeded() {
        guard connections.isEmpty, let key, let endpoint = nearby.first(where: { !refused.contains($0) }) else { return }
        adopt(NWConnection(to: endpoint, using: SyncSecurity.parameters(key: key)), endpoint: endpoint)
    }

    private func retrySoon() {
        retryTask?.cancel()
        retryTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, isEnabled else { return }
            if browser == nil && listener == nil && Self.testPort == nil { start() } else { connectIfNeeded() }
        }
    }

    // MARK: Exchanging libraries

    private func adopt(_ raw: NWConnection, endpoint: NWEndpoint?) {
        let connection = SyncConnection(raw)
        connections.append(connection)
        connection.onEvent = { [weak self, unowned connection] event in
            guard let self else { return }
            switch event {
            case .ready:
                self.status = .connected
                if let mine = try? self.library.snapshot() { connection.send(mine) }
            case .received(let theirs):
                do {
                    try self.library.merge(theirs)
                    self.markSynced()
                    // Reply only if we knew something they didn't; also passes news to any third device.
                    self.broadcast()
                } catch {
                    self.library.problem = "The other device's changes couldn't be saved. \(error.localizedDescription)"
                }
            case .incompatible:
                self.library.problem = "Your devices have different versions of Music Agenda. Update both to sync."
                if let endpoint { self.refused.insert(endpoint) }
            case .closed(let error):
                self.connections.removeAll { $0 === connection }
                self.connectionClosed(error, endpoint: endpoint)
            }
        }
        connection.start()
    }

    private func connectionClosed(_ error: NWError?, endpoint: NWEndpoint?) {
        guard isEnabled, status != .off else { return }
        if connections.contains(where: \.isReady) { return }
        if case .tls = error, let endpoint {
            // Someone else's Mac, or an old code. Try any others before giving up.
            refused.insert(endpoint)
            if nearby.allSatisfy(refused.contains) {
                status = .problem("The code doesn't match your Mac. Pair again with the code shown there.")
                return
            }
        }
        status = .looking
        retrySoon()
    }

    /// Waits for a short lull so a run of taps goes out as one message.
    private func localChange() {
        guard !connections.isEmpty else { return }
        broadcastTask?.cancel()
        broadcastTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            broadcast()
        }
    }

    private func broadcast(force: Bool = false) {
        guard let mine = try? library.snapshot() else { return }
        for connection in connections {
            if force { connection.peerState = nil }
            connection.send(mine)
        }
        if connections.contains(where: \.isReady) { markSynced() }
    }

    private func markSynced() {
        lastSynced = .now
        UserDefaults.standard.set(lastSynced, forKey: "lastSynced")
    }
}

private extension NWListener.State {
    var error: NWError? { switch self { case .failed(let e), .waiting(let e): e; default: nil } }
    var isFailed: Bool { if case .failed = self { true } else { false } }
}

private extension NWBrowser.State {
    var error: NWError? { switch self { case .failed(let e), .waiting(let e): e; default: nil } }
    var isFailed: Bool { if case .failed = self { true } else { false } }
}
