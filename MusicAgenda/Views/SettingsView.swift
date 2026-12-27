import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(Library.self) private var library
    @Environment(SyncService.self) private var sync
    @State private var enteredCode = ""
    @State private var isPairing = false
    @State private var confirmDisable = false
    @State private var backup: BackupFile?
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                syncControls
            } header: {
                Text("Sync")
            } footer: {
                Text("Your Mac and iPhone sync directly with each other, encrypted, while both apps are open nearby. Nothing goes through a server.")
            }

            Section {
                Button("Save a Backup…") {
                    do {
                        backup = BackupFile(data: try library.exportBackup())
                        isExporting = true
                    } catch { message = "The backup couldn't be made. \(error.localizedDescription)" }
                }
                Button("Restore from a Backup…") { isImporting = true }
            } header: {
                Text("Backup")
            } footer: {
                Text("Restoring adds to what's here. Where both have a rating, note or check mark, the newer one is kept.")
            }

            Section("About") {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                LabeledContent("Catalog", value: "Apple iTunes Search")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .fileExporter(isPresented: $isExporting, document: backup, contentType: .json,
                      defaultFilename: "Music Agenda \(Date.now.formatted(.iso8601.year().month().day()))") { result in
            if case .failure(let error) = result { message = "The backup couldn't be saved. \(error.localizedDescription)" }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { restore($0) }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
        .confirmationDialog("Turn off sync?", isPresented: $confirmDisable, titleVisibility: .visible) {
            Button("Turn Off", role: .destructive) { sync.disable() }
        } message: {
            Text("Both libraries stay as they are. To sync again you'll pair with a new code.")
        }
    }

    @ViewBuilder private var syncControls: some View {
        if sync.isEnabled {
            LabeledContent("Status") {
                Label(statusText, systemImage: statusIcon).foregroundStyle(statusColor).multilineTextAlignment(.trailing)
            }
            if let lastSynced = sync.lastSynced {
                LabeledContent("Last Synced") { Text(lastSynced, format: .relative(presentation: .named)) }
            }
            #if os(macOS)
            if let code = sync.code {
                LabeledContent("Pairing Code") { Text(SyncSecurity.display(code)).font(.title3.monospaced().bold()).textSelection(.enabled) }
            }
            #endif
            Button("Sync Now") { sync.syncNow() }
            Button("Turn Off Sync…", role: .destructive) { confirmDisable = true }
        } else {
            #if os(macOS)
            Button("Sync with iPhone") { sync.enableHosting() }
            #else
            Text("On your Mac, open Music Agenda → Settings and choose Sync with iPhone. Then type the code it shows.").font(.subheadline)
            TextField("Pairing code", text: $enteredCode)
                .font(.body.monospaced())
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            Button {
                isPairing = true
                Task {
                    if !(await sync.pair(code: enteredCode)), message == nil {
                        if SyncSecurity.normalize(enteredCode).count != SyncSecurity.codeLength {
                            message = "That code isn't right. It has 10 letters and numbers."
                        } else if case .problem(let reason) = sync.status {
                            message = reason
                        } else {
                            message = "Pairing failed. Try again."
                        }
                    }
                    isPairing = false
                }
            } label: {
                HStack { Text("Pair"); if isPairing { Spacer(); ProgressView() } }
            }
            .disabled(isPairing || SyncSecurity.normalize(enteredCode).count != SyncSecurity.codeLength)
            #endif
        }
    }

    private var statusText: String {
        switch sync.status {
        case .off: "Off"
        case .connected: "Connected"
        case .problem(let text): text
        case .looking:
            #if os(macOS)
            "Waiting for iPhone"
            #else
            "Looking for your Mac"
            #endif
        }
    }

    private var statusIcon: String {
        switch sync.status {
        case .off: "circle"
        case .looking: "antenna.radiowaves.left.and.right"
        case .connected: "checkmark.circle.fill"
        case .problem: "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        switch sync.status {
        case .off, .looking: .secondary
        case .connected: .green
        case .problem: .orange
        }
    }

    private func restore(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            let count = try library.restoreBackup(Data(contentsOf: url))
            message = "Restored \(count) album\(count == 1 ? "" : "s")."
        } catch is DecodingError {
            message = "That file isn't a Music Agenda backup."
        } catch {
            message = "The backup couldn't be read. \(error.localizedDescription)"
        }
    }
}

nonisolated struct BackupFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
