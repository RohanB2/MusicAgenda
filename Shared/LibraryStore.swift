import Foundation
import SwiftData

/// Where the library lives. The app and the widget open the same file.
nonisolated enum LibraryStore {
    #if os(macOS)
    // A team-prefixed group needs no provisioning profile on the Mac, so the installed
    // app keeps opening after a free account's 7-day profile would have expired.
    static let appGroup = "KHK3836CHD.com.rohanbatra.MusicAgenda"
    #else
    static let appGroup = "group.com.rohanbatra.MusicAgenda"
    #endif

    static let widgetKind = "MusicAgendaWidget"

    enum StoreError: LocalizedError {
        case noSharedContainer
        var errorDescription: String? { "The shared library folder isn't available. The app may not be signed correctly." }
    }

    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// Set with `-library Name` on launch, to try things out without touching the real library.
    static var alternateName: String? { UserDefaults.standard.string(forKey: "library") }

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    static func storeURL() throws -> URL {
        guard let folder = containerURL else { throw StoreError.noSharedContainer }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = alternateName.map { "MusicAgenda-\($0)" } ?? "MusicAgenda"
        return folder.appendingPathComponent("\(name).sqlite")
    }

    static var schema: Schema { Schema([Album.self, Track.self, DeletedAlbum.self]) }

    static func makeContainer() throws -> ModelContainer {
        isRunningTests ? try makeInMemoryContainer() : try makeContainer(at: storeURL())
    }

    static func makeContainer(at url: URL) throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
    }

    static func makeInMemoryContainer() throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    // MARK: - Telling the app that the widget changed something

    static let externalChangeName = "com.rohanbatra.MusicAgenda.libraryChangedExternally"

    static func postExternalChange() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(externalChangeName as CFString), nil, nil, true)
    }
}
