import Foundation

/// What the phone keeps on disk between launches: the library.
///
/// **A wrapper around one field looks pointless and isn't.** The file has always
/// been `{"snapshot": …, "outbox": […]}`, and keeping the outer shape means
/// every cache written before the server was retired (2026-08-31) still loads —
/// the `outbox` key is simply an unknown one now, which `JSONDecoder` ignores.
/// Storing a bare `LibrarySnapshot` would fail to decode those files, and since
/// there's no longer a server to re-fetch from, that would be the whole library.
struct CachedState: Codable, Sendable {
    var snapshot: LibrarySnapshot

    static let empty = CachedState(snapshot: .empty)
}

/// Reads and writes the cache file — now the **only** copy of the library on the
/// device, since the phone stopped syncing to a server. `LibraryBackup` is what
/// gets a copy off the device.
struct LocalCache: Sendable {
    let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultURL()
    }

    static func defaultURL() -> URL {
        let directory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        return directory.appending(path: "library-cache.json")
    }

    /// Never throws: a missing or corrupt cache reads as empty. That used to be
    /// cheap — the server held the real library — and now it isn't, which is
    /// what the backup folder is for. It stays non-throwing anyway: a first
    /// launch has no file, and there's nothing useful to do with the error.
    func load() -> CachedState {
        guard let data = try? Data(contentsOf: fileURL) else { return .empty }
        return (try? WireFormat.decoder().decode(CachedState.self, from: data)) ?? .empty
    }

    func save(_ state: CachedState) {
        guard let data = try? WireFormat.encoder().encode(state) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
