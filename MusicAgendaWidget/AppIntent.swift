import AppIntents
import SwiftData
import WidgetKit

struct MarkTrackListenedIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Track Listened"
    static let description = IntentDescription("Marks a specific track as listened.")
    static let isDiscoverable = false

    @Parameter(title: "Track ID") var trackId: String

    init() {}
    init(trackId: String) { self.trackId = trackId }

    /// Writes straight to the library, so it works whether or not the app is open.
    func perform() async throws -> some IntentResult {
        let context = ModelContext(try LibraryStore.makeContainer())
        let id = trackId
        if let track = try context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.id == id })).first, !track.isListened {
            track.isListened = true
            track.listenedChangedAt = .now
            try context.save()
            LibraryStore.postExternalChange()
        }
        return .result()
    }
}
