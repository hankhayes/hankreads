import SwiftUI

/// Where the phone is pointed at the mac mini, plus sync status.
///
/// Everything here is typed in once. `hankreadsd` prints the host, port, and
/// token on startup — that's what these three fields are for.
struct SettingsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var host = ""
    @State private var port = ""
    @State private var token = ""
    @State private var healthResult: HealthResult?
    @State private var isChecking = false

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
