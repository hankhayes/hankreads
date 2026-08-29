import SwiftUI
import UniformTypeIdentifiers

/// Where the phone is pointed at the mac mini, plus sync status.
///
/// Everything here is typed in once. `hankreadsd` prints the host, port, and
/// token on startup — that's what these three fields are for.
struct SettingsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(ObsidianVault.self) private var vault
    @Environment(\.dismiss) private var dismiss

    @State private var host = ""
    @State private var port = ""
    @State private var token = ""
    @State private var healthResult: HealthResult?
    @State private var isChecking = false
    @State private var choosingVault = false
    @State private var vaultError: String?

    private enum HealthResult { case reachable, unreachable }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Host") {
                        TextField("192.168.1.50", text: $host)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Port") {
                        TextField("8780", text: $port)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Token") {
                        TextField("paste token", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("Server")
                } footer: {
                    Text("Run `hankreadsd --token` on the server to print its token.")
                }

                Section {
                    Button {
                        Task { await checkHealth() }
                    } label: {
                        HStack {
                            Text("Test connection")
                            Spacer()
                            if isChecking {
                                ProgressView()
                            } else if let healthResult {
                                Image(systemName: healthResult == .reachable
                                      ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(healthResult == .reachable ? .green : .red)
                            }
                        }
                    }
                    .disabled(host.trimmed.isEmpty || isChecking)
                }

                Section {
                    if vault.isConfigured {
                        LabeledContent("Vault", value: vault.folderName ?? "—")
                        Button("Choose a different folder…") { choosingVault = true }
                        Button("Disconnect", role: .destructive) { vault.forget() }
                    } else {
                        Button("Choose vault folder…") { choosingVault = true }
                    }

                    if let vaultError {
                        Text(vaultError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Obsidian")
                } footer: {
                    // Says "pick the folder" rather than "enter the path"
                    // because there is no path to enter: the vault lives in
                    // Obsidian's private iCloud container, and picking it is
                    // the only thing that grants us access.
                    Text("Pick your vault folder to show reading notes on a book's page. "
                         + "A note is matched when its filename is the book's title. Read-only.")
                }

                Section("Sync") {
                    LabeledContent("Library version", value: "\(store.snapshot.version)")
                    LabeledContent("Books", value: "\(store.snapshot.books.count)")
                    LabeledContent("Sessions", value: "\(store.snapshot.sessions.count)")

                    if store.hasPendingWrites {
                        LabeledContent("Pending writes") {
                            Text("\(store.state.outbox.count)")
                                .foregroundStyle(.orange)
                        }
                    }

                    if let lastSynced = store.lastSyncedAt {
                        LabeledContent(
                            "Last synced",
                            value: lastSynced.formatted(.relative(presentation: .named))
                        )
                    }

                    if let error = store.syncError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Button("Sync now") {
                        Task { await store.sync() }
                    }
                    .disabled(store.isSyncing)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        save()
                        dismiss()
                    }
                }
            }
            .fileImporter(isPresented: $choosingVault, allowedContentTypes: [.folder]) { result in
                switch result {
                case let .success(url):
                    do {
                        try vault.choose(url)
                        vaultError = nil
                    } catch {
                        vaultError = error.localizedDescription
                    }
                case let .failure(error):
                    vaultError = error.localizedDescription
                }
            }
            .onAppear {
                host = store.settings.host
                port = String(store.settings.port)
                token = store.settings.token
            }
        }
    }

    private func save() {
        // Assigning triggers the store's didSet, which persists and re-syncs.
        store.settings = ServerSettings(
            host: host.trimmed,
            port: Int(port.trimmed) ?? 8780,
            token: token.trimmed
        )
    }

    private func checkHealth() async {
        isChecking = true
        defer { isChecking = false }
        let candidate = ServerSettings(
            host: host.trimmed,
            port: Int(port.trimmed) ?? 8780,
            token: token.trimmed
        )
        let ok = await SyncClient().health(settings: candidate)
        healthResult = ok ? .reachable : .unreachable
    }
}
