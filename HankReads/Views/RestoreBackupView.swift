import SwiftUI

/// Picks a backup file and replaces the library with it.
///
/// Lists every backup rather than silently taking the newest: the newest is the
/// obvious choice most of the time, but the reason to keep every file is to be
/// able to reach past a bad one.
struct RestoreBackupView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(LibraryBackup.self) private var backup
    @Environment(\.dismiss) private var dismiss

    /// Nil while the folder is still being read, so an empty folder and an
    /// unread one don't both show "No backups".
    @State private var entries: [LibraryBackup.Entry]?
    @State private var confirming: LibraryBackup.Entry?
    @State private var isRestoring = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let entries {
                    if entries.isEmpty {
                        ContentUnavailableView(
                            "No backups",
                            systemImage: "externaldrive.badge.questionmark",
                            description: Text("Nothing in \(backup.folderName ?? "that folder") "
                                              + "looks like a HankReads backup.")
                        )
                    } else {
                        Section {
                            ForEach(entries) { entry in
                                Button { confirming = entry } label: { row(entry) }
                                    .disabled(isRestoring)
                            }
                        } footer: {
                            Text("Restoring replaces everything in the app with the "
                                 + "contents of the file you pick. The library as it "
                                 + "is now is backed up first.")
                        }
                    }
                } else {
                    HStack { ProgressView(); Text("Reading folder…") }
                }

                if let error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            .navigationTitle("Restore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(isRestoring)
                }
            }
            .task { entries = await backup.list() }
            .confirmationDialog(
                "Replace your library?",
                isPresented: Binding(
                    get: { confirming != nil },
                    set: { if !$0 { confirming = nil } }
                ),
                titleVisibility: .visible,
                presenting: confirming
            ) { entry in
                Button("Restore", role: .destructive) { restore(entry) }
                Button("Cancel", role: .cancel) {}
            } message: { entry in
                Text("\(entry.date.formatted(date: .abbreviated, time: .shortened)) "
                     + "will replace all \(store.snapshot.books.count) books currently in the app.")
            }
        }
    }

    private func row(_ entry: LibraryBackup.Entry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                .foregroundStyle(.primary)
            HStack(spacing: 6) {
                Text(entry.byteCount.formatted(.byteCount(style: .file)))
                if !entry.isDownloaded {
                    // Restorable, just not yet local — tapping it downloads
                    // first. Said here so a pause on tap isn't a mystery.
                    Label("in iCloud", systemImage: "icloud.and.arrow.down")
                        .labelStyle(.titleAndIcon)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func restore(_ entry: LibraryBackup.Entry) {
        isRestoring = true
        Task {
            defer { isRestoring = false }
            // The current library goes into the folder first, so a restore is
            // itself undoable — which matters more now that the backup folder
            // is the only copy off this device. Forced past the unchanged
            // check, and skipped when there's nothing to save.
            await backup.backUp(store.snapshot, manual: true)

            do {
                let snapshot = try await backup.read(entry)
                store.adopt(snapshot)
                dismiss()
            } catch {
                // `self.` is load-bearing: the caught `error` shadows the state
                // property of the same name.
                self.error = error.localizedDescription
            }
        }
    }
}
