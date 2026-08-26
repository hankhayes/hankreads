import Foundation

/// What the phone keeps on disk between launches: the last library it saw from
/// the server, plus any writes that haven't reached the server yet.
///
/// Both live in **one file** so a single atomic write keeps them consistent.
/// Saving them separately could crash between the two and leave an outbox
/// referring to a snapshot that was never stored.
struct CachedState: Codable, Sendable {
    var snapshot: LibrarySnapshot
    /// Writes made locally and not yet acknowledged by the server, in the order
    /// they happened. Replayed on the next successful sync.
    var outbox: [Mutation]

    static let empty = CachedState(snapshot: .empty, outbox: [])
}

/// Reads and writes the cache file. The mac mini is the source of truth; this
/// is what makes the app usable on the subway, and what makes launch instant
/// instead of a spinner over the network.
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

    /// Never throws: a missing or corrupt cache is a cold start, not a failure.
    /// The server still holds the real library, so the worst case is one sync.
    func load() -> CachedState {
        guard let data = try? Data(contentsOf: fileURL) else { return .empty }
        return (try? WireFormat.decoder().decode(CachedState.self, from: data)) ?? .empty
    }

    func save(_ state: CachedState) {
        guard let data = try? WireFormat.encoder().encode(state) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
