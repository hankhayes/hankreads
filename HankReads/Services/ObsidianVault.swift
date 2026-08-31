import Foundation

/// Read-only access to reading notes kept in an Obsidian vault.
///
/// **We cannot reach the vault by path.** Obsidian stores its iCloud vaults in
/// its own ubiquity container, and an app's iCloud storage is private to it —
/// there's no entitlement that opens someone else's. The only supported route
/// is a document-picker grant: the owner picks the vault folder once in
/// Settings, and we keep a **security-scoped bookmark** that survives launches.
///
/// (`BookmarkCreationOptions.withSecurityScope` is macOS-only — it isn't in the
/// iOS SDK at all. On iOS a URL that came from the picker is *already*
/// security-scoped and a plain `bookmarkData()` preserves that; it just has to
/// be wrapped in `startAccessingSecurityScopedResource()` at read time.)
///
/// **Strictly read-only, and that is a hard requirement.** The vault is the
/// owner's actual writing and losing any of it is unacceptable, so every call
/// in this type is a read: `bookmarkData`, `startAccessingSecurityScopedResource`,
/// `FileManager.enumerator`, and `String(contentsOf:)`. Nothing creates,
/// modifies, moves, or deletes, and no API that repairs or materialises files
/// is called either — see `contents(of:)`.
///
/// Note the one thing this *can't* control: the picker hands back a read-write
/// grant, and iOS offers no way to ask for a narrower one. The guarantee is
/// that this code never writes, not that the OS forbids it. Keep it that way —
/// a write anywhere in this file is a bug, not a feature.
@MainActor
@Observable
final class ObsidianVault {
    /// Not private: `LibraryBackup` reads it to refuse a backup folder at or
    /// inside the vault. Sharing the constant rather than repeating the string
    /// means renaming the key can't silently disarm that check.
    static let bookmarkKey = "obsidianVaultBookmark"
    private static let nameKey = "obsidianVaultName"

    /// Name of the chosen folder, for display in Settings. Nil when unset.
    private(set) var folderName: String?

    private var bookmark: Data?
    private let defaults: UserDefaults

    var isConfigured: Bool { bookmark != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        bookmark = defaults.data(forKey: Self.bookmarkKey)
        folderName = defaults.string(forKey: Self.nameKey)
    }

    /// Records the folder the owner picked in the document picker.
    ///
    /// The URL arrives security-scoped and has to be *open* while the bookmark
    /// is minted, or the bookmark won't carry the grant.
    func choose(_ url: URL) throws {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }

        let data = try url.bookmarkData()
        bookmark = data
        folderName = url.lastPathComponent
        defaults.set(data, forKey: Self.bookmarkKey)
        defaults.set(folderName, forKey: Self.nameKey)
    }

    func forget() {
        bookmark = nil
        folderName = nil
        defaults.removeObject(forKey: Self.bookmarkKey)
        defaults.removeObject(forKey: Self.nameKey)
    }

    /// A note found in the vault. Carries its location as well as its text so
    /// the reader can name the actual file and hand it to the Files app.
    struct Note: Sendable, Equatable {
        let url: URL
        let text: String

        /// `East of Eden.md`. Taken from the URL we already have rather than
        /// rebuilt from the title — notes are always `.md`, so there's no
        /// extension logic here, and this stays right for the one case where
        /// filename and title differ (a title whose `:` Obsidian couldn't
        /// keep).
        var filename: String { url.lastPathComponent }
    }

    /// The note whose filename matches `title`, or nil if the vault isn't set
    /// up or has no such note.
    func note(titled title: String) async -> Note? {
        guard let bookmark else { return nil }
        return await Self.readNote(titled: title, bookmark: bookmark)
    }

    // MARK: - Off the main actor
    //
    // `nonisolated` so the directory walk and the file read run on the
    // concurrent executor. Only `Data` and `String` cross the boundary.

    private nonisolated static func readNote(titled title: String, bookmark: Data) async -> Note? {
        var stale = false
        guard let root = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        else { return nil }

        let opened = root.startAccessingSecurityScopedResource()
        defer { if opened { root.stopAccessingSecurityScopedResource() } }

        guard let file = findNote(titled: title, under: root),
              let text = contents(of: file)
        else { return nil }
        return Note(url: file, text: text)
    }

    /// Searches the whole vault, not just its root — Obsidian vaults are
    /// usually foldered, and the owner shouldn't have to care where a note
    /// happens to live.
    ///
    /// Internal rather than private so a headless harness can point it at a
    /// scratch directory; everything above it needs a real picker grant.
    nonisolated static func findNote(titled title: String, under root: URL) -> URL? {
        // `.skipsHiddenFiles` also skips `.obsidian/`, the config directory.
        guard let files = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return nil }

        let wanted = comparable(title)
        var loose: URL?

        for case let url as URL in files where url.pathExtension.lowercased() == "md" {
            let name = url.deletingPathExtension().lastPathComponent
            if name.compare(title, options: .caseInsensitive) == .orderedSame { return url }
            // Keep looking for an exact match; settle for this only at the end.
            if loose == nil, comparable(name) == wanted { loose = url }
        }
        return loose
    }

    /// Obsidian can't put `\ / : * ? " < > |` in a filename, so a book titled
    /// *Book: A Story* is filed under something without the colon. Comparing
    /// with those stripped and whitespace collapsed lets the match survive it.
    nonisolated static func comparable(_ text: String) -> String {
        let illegal = CharacterSet(charactersIn: #"\/:*?"<>|"#)
        return text.components(separatedBy: illegal)
            .joined(separator: " ")
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// A plain read, and nothing else.
    ///
    /// An un-materialised iCloud file would read as an error here, and there
    /// *is* an API for that — `startDownloadingUbiquitousItem`. It is
    /// deliberately not used: the vault is pinned "Keep Downloaded", so the
    /// bytes are always local, and that call is the only thing this type could
    /// do that acts on the vault rather than merely looking at it. A missing
    /// note is a nil, never a repair attempt.
    private nonisolated static func contents(of url: URL) -> String? {
        try? String(contentsOf: url, encoding: .utf8)
    }
}
