import SwiftUI
import UniformTypeIdentifiers

/// The two folders the app is pointed at, the website feed, and what's in the
/// library.
///
/// It used to open on host/port/token for the mac mini. That's gone with the
/// server (2026-08-31) — there is nothing to configure to make the app work, and
/// both remaining sections are optional extras.
struct SettingsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(ObsidianVault.self) private var vault
    @Environment(LibraryBackup.self) private var backup
    @Environment(WebsitePublisher.self) private var website
    @Environment(\.dismiss) private var dismiss

    /// The same key the app root reads, so picking a segment repaints
    /// immediately rather than on the next launch.
    @AppStorage(Appearance.storageKey) private var appearance: Appearance = .auto

    /// **One importer for both folders**, chosen by `pickTarget`.
    ///
    /// Not two `.fileImporter` modifiers in the same hierarchy: SwiftUI runs the
    /// outermost and the inner one never presents. That was a real bug — the
    /// vault's importer sat on the `NavigationStack` and silently swallowed the
    /// backup section's, so "Choose backup folder…" did nothing at all.
    ///
    /// `pickTarget` is written only when a button is tapped, never cleared by
    /// the presentation binding, so it's still correct when the completion
    /// handler runs.
    @State private var isPickingFolder = false
    @State private var pickTarget: PickTarget = .vault

    @State private var vaultError: String?
    @State private var backupError: String?

    /// **One `.sheet(item:)` for every screen**, the same rule as the importer
    /// above and as HomeView's: a second `.sheet(isPresented:)` alongside the
    /// first never presents.
    @State private var sheet: SheetTarget?

    /// Set by the intro's Continue button, read once the intro has finished
    /// dismissing. The folder picker can't be raised from inside the sheet —
    /// that hierarchy is on its way out — so it waits for `onDismiss`.
    @State private var pickingVaultAfterIntro = false

    private enum PickTarget { case vault, backup }

    private enum SheetTarget: String, Identifiable {
        case obsidianIntro, restoreBackup, websiteSetup
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    // The section header already says "Appearance"; the label
                    // would repeat it. Hiding rather than removing keeps it for
                    // VoiceOver, which reads the control on its own.
                    .labelsHidden()
                }

                Section {
                    if vault.isConfigured {
                        LabeledContent("Vault", value: vault.folderName ?? "—")
                        Button("Choose a different folder…") { pick(.vault) }
                        Button("Disconnect", role: .destructive) { vault.forget() }
                    } else {
                        // Goes through the intro rather than straight to the
                        // picker: a document picker landing on Obsidian's
                        // container with no explanation is a strange first
                        // thing to meet, and the read-only promise is worth
                        // making before the grant, not after. "Choose a
                        // different folder…" above skips it — by then you know.
                        Button("Connect an Obsidian vault") { sheet = .obsidianIntro }
                    }

                    if let vaultError {
                        Text(vaultError).font(.caption).foregroundStyle(.red)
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

                backupSection

                websiteSection

                Section("Library") {
                    LabeledContent("Books", value: "\(store.snapshot.books.count)")
                    LabeledContent("Sessions", value: "\(store.snapshot.sessions.count)")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
                choose(result)
            }
            .sheet(item: $sheet, onDismiss: pickVaultIfContinuing) { target in
                switch target {
                case .obsidianIntro:
                    ObsidianIntroView { pickingVaultAfterIntro = true }
                case .restoreBackup:
                    RestoreBackupView()
                case .websiteSetup:
                    WebsiteSetupView()
                }
            }
        }
        // No `.preferredColorScheme` here, deliberately. This sheet used to
        // apply its own because the root's didn't reach it; that fixed light
        // and dark but not Auto, and the two repainted at visibly different
        // speeds. The window override in `Appearance.apply` covers this screen
        // along with everything behind it.
    }

    // MARK: - Backup

    @ViewBuilder
    private var backupSection: some View {
        Section {
            if backup.isConfigured {
                LabeledContent("Folder", value: backup.folderName ?? "—")

                if let last = backup.lastBackupAt {
                    LabeledContent(
                        "Last backup",
                        value: last.formatted(.relative(presentation: .named))
                    )
                }

                Button {
                    Task { await backup.backUp(store.snapshot, manual: true) }
                } label: {
                    HStack {
                        Text("Back up now")
                        Spacer()
                        if backup.isWorking { ProgressView() }
                    }
                }
                .disabled(backup.isWorking || store.snapshot.books.isEmpty)

                Button("Restore from a backup…") { sheet = .restoreBackup }
                    .disabled(backup.isWorking)

                Button("Choose a different folder…") { pick(.backup) }
                Button("Forget this folder", role: .destructive) { backup.forget() }
            } else {
                Button("Choose backup folder…") { pick(.backup) }
            }

            if let message = backupStatus {
                Text(message.text)
                    .font(.caption)
                    .foregroundStyle(message.isError ? .red : .secondary)
            }
        } header: {
            Text("Backup")
        } footer: {
            Text("A new file is written each time the app closes, and nothing is ever "
                 + "overwritten. Pick a folder in iCloud Drive so the backups reach a "
                 + "new phone — it's the only copy of your library off this device.")
        }
    }

    /// The outcome of the last backup, in words. One that deliberately wrote
    /// nothing has to read differently from one that failed.
    private var backupStatus: (text: String, isError: Bool)? {
        if let backupError { return (backupError, true) }
        return switch backup.lastOutcome {
        case .written(let name):  ("Saved \(name).", false)
        case .unchanged:          ("Nothing has changed since the last backup.", false)
        case .empty:              ("There's nothing in the library to back up yet.", false)
        case .failed(let reason): (reason, true)
        case nil:                 nil
        }
    }

    // MARK: - Website

    @ViewBuilder
    private var websiteSection: some View {
        Section {
            if website.isConfigured {
                if let last = website.lastPublishedAt {
                    LabeledContent(
                        "Last published",
                        value: last.formatted(.relative(presentation: .named))
                    )
                }

                Button {
                    Task { await website.publish(store.snapshot.readingFeed) }
                } label: {
                    HStack {
                        Text("Publish reading list")
                        Spacer()
                        if website.isWorking { ProgressView() }
                    }
                }
                // An empty feed would clear the list on the site: a fresh
                // install before its restore, most likely.
                .disabled(website.isWorking || store.snapshot.readingFeed.isEmpty)

                // What the site fetches. Only known after the first publish,
                // since GitHub's answer is what says whose gist it is. Long-press
                // to copy.
                if let url = website.feedURL {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Feed address")
                        Text(url.absoluteString)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }

                Button("Change gist or token…") { sheet = .websiteSetup }
                Button("Disconnect", role: .destructive) { website.forget() }
            } else {
                Button("Set up publishing…") { sheet = .websiteSetup }
            }

            if let message = websiteStatus {
                Text(message.text)
                    .font(.caption)
                    .foregroundStyle(message.isError ? .red : .secondary)
            }
        } header: {
            Text("Website")
        } footer: {
            Text("Publishes the \(ReadingFeed.finishedLimit) books you finished most "
                 + "recently, and what you're reading now, to a GitHub gist your "
                 + "website can fetch. Titles, authors, ISBNs, covers and dates; "
                 + "never ratings or reviews.")
        }
    }

    private var websiteStatus: (text: String, isError: Bool)? {
        switch website.lastOutcome {
        case .published(let count): ("Published \(count) \(count == 1 ? "book" : "books").", false)
        case .failed(let reason):   (reason, true)
        case nil:                   nil
        }
    }

    // MARK: - Picking

    /// Runs after *any* of the sheets closes, so it checks the flag rather
    /// than assuming which one it was — swiping the intro away instead of
    /// tapping Continue has to leave the picker alone.
    private func pickVaultIfContinuing() {
        guard pickingVaultAfterIntro else { return }
        pickingVaultAfterIntro = false
        pick(.vault)
    }

    private func pick(_ target: PickTarget) {
        pickTarget = target
        isPickingFolder = true
    }

    private func choose(_ result: Result<URL, Error>) {
        let failure: String?
        switch result {
        case let .success(url):
            do {
                switch pickTarget {
                case .vault:  try vault.choose(url)
                case .backup: try backup.choose(url)
                }
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
        case let .failure(error):
            failure = error.localizedDescription
        }

        switch pickTarget {
        case .vault:  vaultError = failure
        case .backup: backupError = failure
        }
    }
}
