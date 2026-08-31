import CryptoKit
import Foundation

/// Writes the library to a folder the owner picks — in practice one they made in
/// iCloud Drive — and reads it back on a new phone.
///
/// **This is backup and restore, not sync.** There is one writer and one device;
/// nothing here reconciles anything. The app stays perfectly usable with no
/// folder chosen, and the mac mini remains the live source of truth.
///
/// **It needs no iCloud entitlement**, which is the whole reason it can exist
/// today. Reaching our *own* ubiquity container — the thing that would put a
/// branded HankReads folder in iCloud Drive, the way Obsidian has one — requires
/// the iCloud capability and so a paid developer account. A folder the owner
/// picks and grants us is a plain document-picker grant, exactly like
/// `ObsidianVault`, and works on a free team and in the simulator. The cost is
/// cosmetic: it's an ordinary folder with an ordinary folder icon.
///
/// **Append-only.** Every backup is a new timestamped file and nothing is ever
/// overwritten or deleted. That's what makes the dangerous case survivable: a
/// fresh install that writes before you've restored leaves one useless file
/// beside the good ones rather than on top of them. Pruning is deliberately not
/// implemented — the folder is in Files and can be tidied by hand.
///
/// Unlike `ObsidianVault`, this type **writes**, so the two must never point at
/// the same place. `choose(_:)` refuses a folder at or inside the vault and
/// `backUp` checks again before every write, since either bookmark can be
/// re-pointed afterwards.
@MainActor
@Observable
final class LibraryBackup {
    private static let bookmarkKey = "backupFolderBookmark"
    private static let nameKey = "backupFolderName"
    private static let hashKey = "backupLastHash"
    private static let dateKey = "backupLastDate"

    /// Name of the chosen folder, for display in Settings. Nil when unset.
    private(set) var folderName: String?
    private(set) var lastBackupAt: Date?
    private(set) var lastOutcome: Outcome?
    private(set) var isWorking = false

    private var bookmark: Data?
    private let defaults: UserDefaults

    var isConfigured: Bool { bookmark != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        bookmark = defaults.data(forKey: Self.bookmarkKey)
        folderName = defaults.string(forKey: Self.nameKey)
        lastBackupAt = defaults.object(forKey: Self.dateKey) as? Date
    }

    /// What the last attempt did. Surfaced in Settings so a backup that
    /// deliberately wrote nothing doesn't look like one that failed.
    enum Outcome: Sendable, Equatable {
        case written(String)
        /// The library is byte-identical to the last file written, so a new one
        /// would only be clutter.
        case unchanged
        /// Nothing to back up. Also the guard that stops a fresh install from
        /// dropping an empty library into a folder full of real ones.
        case empty
        case failed(String)
    }

    /// One backup file in the folder.
    struct Entry: Identifiable, Sendable, Hashable {
        let url: URL
        /// Read from the filename, which is the same thing the Files app sorts
        /// by — so this list and that one can't disagree.
        let date: Date
        let byteCount: Int
        /// False when iCloud has evicted the bytes and only a placeholder is on
        /// the device. Restoring one is still possible; it just has to download
        /// first.
        let isDownloaded: Bool

        var id: URL { url }
        var filename: String { url.lastPathComponent }
    }

    // MARK: - Choosing the folder

    /// Records the folder the owner picked in the document picker.
    ///
    /// The URL arrives security-scoped and has to be *open* while the bookmark
    /// is minted, or the bookmark won't carry the grant.
    func choose(_ url: URL) throws {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }

        if let vault = resolvedVaultRoot(), Self.isAtOrInside(url, vault) {
            throw BackupError.insideVault
        }

        let data = try url.bookmarkData()
        bookmark = data
        folderName = url.lastPathComponent
        defaults.set(data, forKey: Self.bookmarkKey)
        defaults.set(folderName, forKey: Self.nameKey)
        // A different folder holds none of our files, so the unchanged-check
        // must not suppress the first write into it.
        defaults.removeObject(forKey: Self.hashKey)
        lastOutcome = nil
    }

    func forget() {
        bookmark = nil
        folderName = nil
        lastBackupAt = nil
        lastOutcome = nil
        for key in [Self.bookmarkKey, Self.nameKey, Self.hashKey, Self.dateKey] {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: - Writing

    /// Writes a new backup file, unless there's no reason to.
    ///
    /// `manual` is the "Back up now" button and forces a write past the
    /// unchanged check — the escape hatch for a folder that was emptied by hand,
    /// where the stored hash would otherwise claim a backup exists that doesn't.
    func backUp(_ snapshot: LibrarySnapshot, manual: Bool = false) async {
        guard let bookmark, !isWorking else { return }
        // Never let an empty library into the folder. On a new phone the app is
        // empty until you restore, and backgrounding it before you do is the one
        // sequence that could bury the real backups under a useless one.
        guard !snapshot.books.isEmpty else { lastOutcome = .empty; return }

        isWorking = true
        defer { isWorking = false }

        guard let data = try? WireFormat.encoder().encode(snapshot) else {
            lastOutcome = .failed("The library couldn't be encoded.")
            return
        }

        // Hashed rather than compared against the last file, which would mean
        // reading the folder on every backgrounding. Most times the app closes
        // nothing has changed, and without this the folder would collect a file
        // per launch instead of a file per thing you actually read.
        let hash = Self.digest(data)
        if !manual, hash == defaults.string(forKey: Self.hashKey) {
            lastOutcome = .unchanged
            return
        }

        let vault = defaults.data(forKey: ObsidianVault.bookmarkKey)

        switch await Self.write(data, at: Date(), bookmark: bookmark, vaultBookmark: vault) {
        case .failed(let reason):
            lastOutcome = .failed(reason)

        case .wrote(let name):
            defaults.set(hash, forKey: Self.hashKey)
            let now = Date()
            lastBackupAt = now
            defaults.set(now, forKey: Self.dateKey)
            lastOutcome = .written(name)
        }
    }

    enum WriteResult: Sendable, Equatable {
        case wrote(String)
        case failed(String)
    }

    // MARK: - Reading

    /// Every backup in the folder, newest first. Anything that isn't one of ours
    /// is ignored, so the folder can hold other things.
    func list() async -> [Entry] {
        guard let bookmark else { return [] }
        return await Self.entries(bookmark: bookmark)
    }

    func read(_ entry: Entry) async throws -> LibrarySnapshot {
        guard let bookmark else { throw BackupError.notConfigured }
        return try await Self.load(entry.url, bookmark: bookmark)
    }

    private func resolvedVaultRoot() -> URL? {
        guard let data = defaults.data(forKey: ObsidianVault.bookmarkKey) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    }

    // MARK: - Off the main actor
    //
    // `nonisolated` so file work runs on the concurrent executor. The variants
    // taking a `root: URL` are internal rather than private so a headless
    // harness can point them at a scratch directory — everything above them
    // needs a real picker grant, which a harness can't mint.

    private nonisolated static func write(
        _ data: Data,
        at date: Date,
        bookmark: Data,
        vaultBookmark: Data?
    ) async -> WriteResult {
        var stale = false
        guard let root = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else {
            return .failed("The backup folder can't be reached. Choose it again.")
        }
        let opened = root.startAccessingSecurityScopedResource()
        defer { if opened { root.stopAccessingSecurityScopedResource() } }

        // Checked again here, not just at `choose`. Either bookmark can be
        // re-pointed later, and the vault is the one folder in this app that
        // must never be written to.
        if let vaultBookmark {
            var vaultStale = false
            if let vault = try? URL(resolvingBookmarkData: vaultBookmark, bookmarkDataIsStale: &vaultStale),
               isAtOrInside(root, vault) {
                return .failed("That folder is inside your Obsidian vault. "
                               + "HankReads never writes there.")
            }
        }

        return write(data, at: date, into: root)
    }

    /// Writes one backup and reports the name it ended up with.
    ///
    /// Takes a date rather than a filename because it may have to move it. The
    /// stamp is only accurate to the second, so **two backups inside the same
    /// second would produce the same name** and the later one would replace the
    /// earlier — quietly breaking the append-only promise the whole scheme rests
    /// on. Reachable in ordinary use: tapping "Back up now" twice, or the safety
    /// copy a restore takes moments after one.
    ///
    /// So it walks forward a second at a time until the name is free. The file
    /// can end up stamped a few seconds after the fact; it stays unique, stays
    /// in order, and never lands on an existing backup.
    nonisolated static func write(_ data: Data, at date: Date, into root: URL) -> WriteResult {
        var stamp = date
        var name = filename(for: stamp)
        var attempts = 0
        while FileManager.default.fileExists(atPath: root.appending(path: name).path) {
            attempts += 1
            guard attempts <= 120 else {
                return .failed("Couldn't find an unused name in the backup folder.")
            }
            stamp = stamp.addingTimeInterval(1)
            name = filename(for: stamp)
        }

        do {
            // Atomic, so an interrupted write can't leave a half-file that looks
            // like a restore point. `NSFileCoordinator` is not used: it buys
            // coordination between writers, there is only ever one, and its
            // coordinated block would tie up a cooperative thread.
            try data.write(to: root.appending(path: name), options: .atomic)
            return .wrote(name)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private nonisolated static func entries(bookmark: Data) async -> [Entry] {
        var stale = false
        guard let root = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else {
            return []
        }
        let opened = root.startAccessingSecurityScopedResource()
        defer { if opened { root.stopAccessingSecurityScopedResource() } }
        return entries(in: root)
    }

    nonisolated static func entries(in root: URL) -> [Entry] {
        // Hidden files are **not** skipped, unlike the vault walk. An evicted
        // iCloud file is represented by a hidden `.name.icloud` placeholder, and
        // skipping those would make a backup vanish from this list exactly when
        // it's needed — a new phone, where nothing has downloaded yet.
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.fileSizeKey],
            options: []
        ) else { return [] }

        var found: [String: Entry] = [:]
        for url in urls {
            let entryName = url.lastPathComponent
            guard let name = backupName(forEntry: entryName), let date = date(from: name) else {
                continue
            }
            let downloaded = name == entryName
            // A folder can hold both the placeholder and the file mid-download.
            // The real file wins; otherwise they'd list twice.
            if let existing = found[name], existing.isDownloaded { continue }
            found[name] = Entry(
                url: root.appending(path: name),
                date: date,
                byteCount: (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0,
                isDownloaded: downloaded
            )
        }
        return found.values.sorted { $0.date > $1.date }
    }

    private nonisolated static func load(_ url: URL, bookmark: Data) async throws -> LibrarySnapshot {
        var stale = false
        guard let root = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else {
            throw BackupError.folderUnreachable
        }
        let opened = root.startAccessingSecurityScopedResource()
        defer { if opened { root.stopAccessingSecurityScopedResource() } }

        try await materialize(url)
        return try WireFormat.decoder().decode(LibrarySnapshot.self, from: Data(contentsOf: url))
    }

    /// Pulls the bytes down if iCloud has evicted them.
    ///
    /// `ObsidianVault` pointedly refuses to call `startDownloadingUbiquitousItem`
    /// — but that rule is about not acting on the owner's writing, and this is
    /// our own backup file. Restoring onto a new phone is precisely the moment
    /// nothing in the folder is local yet.
    private nonisolated static func materialize(_ url: URL) async throws {
        let key: Set<URLResourceKey> = [.ubiquitousItemDownloadingStatusKey]
        func isCurrent() -> Bool {
            (try? url.resourceValues(forKeys: key))?.ubiquitousItemDownloadingStatus == .current
        }
        // A file that isn't in iCloud at all reports no status and is already
        // readable, so the download is only attempted when one is present.
        guard (try? url.resourceValues(forKeys: key))?.ubiquitousItemDownloadingStatus != nil else {
            return
        }
        if isCurrent() { return }

        try FileManager.default.startDownloadingUbiquitousItem(at: url)
        // Polled rather than watched with `NSMetadataQuery`, which would need a
        // live query object on a run loop to observe a single file once.
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(500))
            if isCurrent() { return }
        }
        throw BackupError.notDownloaded
    }

    // MARK: - Names
    //
    // `hankreads-2026-08-31-143022.json`. Zero-padded and biggest-unit-first so
    // sorting by name sorts by date, which is how the folder reads in Files.

    // `nonisolated` because the naming helpers below are: the class is
    // `@MainActor`, which isolates its statics too unless they opt out.
    private nonisolated static let prefix = "hankreads-"
    private nonisolated static let suffix = ".json"

    nonisolated static func filename(for date: Date) -> String {
        let c = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date
        )
        func pad(_ value: Int?) -> String {
            let n = value ?? 0
            return n < 10 ? "0\(n)" : "\(n)"
        }
        let year = c.year ?? 0
        return "\(prefix)\(year)-\(pad(c.month))-\(pad(c.day))"
            + "-\(pad(c.hour))\(pad(c.minute))\(pad(c.second))\(suffix)"
    }

    /// The backup a directory entry stands for — itself, or the file an iCloud
    /// placeholder is holding a space for. Nil for anything that isn't ours.
    nonisolated static func backupName(forEntry entry: String) -> String? {
        if entry.hasPrefix("."), entry.hasSuffix(".icloud") {
            let inner = String(entry.dropFirst().dropLast(".icloud".count))
            return isBackupName(inner) ? inner : nil
        }
        return isBackupName(entry) ? entry : nil
    }

    private nonisolated static func isBackupName(_ name: String) -> Bool {
        name.hasPrefix(prefix) && name.hasSuffix(suffix) && date(from: name) != nil
    }

    /// Parsed by hand rather than with a `DateFormatter`, which isn't `Sendable`
    /// and can't be a shared `static let` under strict concurrency.
    nonisolated static func date(from name: String) -> Date? {
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
        let stamp = name.dropFirst(prefix.count).dropLast(suffix.count)
        let parts = stamp.split(separator: "-")
        guard parts.count == 4, parts[3].count == 6,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let hour = Int(parts[3].prefix(2)),
              let minute = Int(parts[3].dropFirst(2).prefix(2)),
              let second = Int(parts[3].suffix(2))
        else { return nil }

        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return Calendar.current.date(from: components)
    }

    /// True when `candidate` is `folder` or sits somewhere inside it. Compared by
    /// path components, so `/a/bc` isn't treated as living inside `/a/b`.
    nonisolated static func isAtOrInside(_ candidate: URL, _ folder: URL) -> Bool {
        let inner = candidate.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let outer = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        guard inner.count >= outer.count else { return false }
        return Array(inner.prefix(outer.count)) == outer
    }

    /// Stable across launches, unlike `hashValue`, which is seeded per process
    /// and would report every library as changed on the first backup after a
    /// cold start.
    nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

enum BackupError: Error, LocalizedError, Equatable {
    case notConfigured
    case folderUnreachable
    case insideVault
    case notDownloaded

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            "No backup folder chosen yet."
        case .folderUnreachable:
            "The backup folder can't be reached. Choose it again."
        case .insideVault:
            "That folder is inside your Obsidian vault. Pick one outside it — "
            + "HankReads never writes to the vault."
        case .notDownloaded:
            "That backup hasn't finished downloading from iCloud."
        }
    }
}
