import Foundation

/// The canonical library, held as **one JSON file** on the mac mini.
///
/// Why a file and not SQLite: a lifetime of reading is a few thousand rows,
/// writes arrive a handful of times a day from exactly one device, and the
/// whole point of the family's "everything is a portable file" habit is that
/// you can read your own data without the app. `library.json` is greppable,
/// diffable, trivially backed up, and restorable by copying it back. SQLite
/// would buy concurrency this workload never has.
///
/// An `actor` because `NWListener` hands connections to arbitrary queues —
/// this serializes every read and write without any locking at the call sites.
actor LibraryFileStore {
    private let fileURL: URL
    private let backupURL: URL
    private var snapshot: LibrarySnapshot

    init(directory: URL) throws {
        self.fileURL = directory.appending(path: "library.json")
        self.backupURL = directory.appending(path: "library.json.bak")

        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )

        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)
            self.snapshot = try WireFormat.decoder().decode(LibrarySnapshot.self, from: data)
        } else {
            self.snapshot = .empty
        }
    }

    var current: LibrarySnapshot { snapshot }

    var location: URL { fileURL }

    /// Applies mutations in the order received, bumps the version, persists,
    /// and returns the new canonical snapshot.
    ///
    /// The version bump is what tells the phone "the server moved on." It is
    /// bumped **only here**, so a client can never fabricate one.
    func apply(_ mutations: [Mutation]) throws -> LibrarySnapshot {
        guard !mutations.isEmpty else { return snapshot }
        snapshot.apply(mutations)
        snapshot.version += 1
        try persist()
        return snapshot
    }

    private func persist() throws {
        let data = try WireFormat.encoder().encode(snapshot)

        // Keep the previous good file as a one-deep backup. This is a reading
        // log built up over years; the cost of a spare copy is nothing next to
        // the cost of losing it to a bad write.
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try? FileManager.default.removeItem(at: backupURL)
            try? FileManager.default.copyItem(at: fileURL, to: backupURL)
        }

        // `.atomic` writes to a temp file and renames, so a crash mid-write
        // leaves the old file intact rather than a truncated one.
        try data.write(to: fileURL, options: .atomic)
    }

    /// Default location: `~/Library/Application Support/HankReads/`.
    /// `nonisolated` so it can be used as a default argument (which is
    /// evaluated in a nonisolated context under Swift 6).
    nonisolated static func defaultDirectory() -> URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "HankReads")
    }
}

/// The shared secret between phone and server, minted once and kept beside the
/// library file. Printed at startup so a headless mac mini can be read over SSH.
enum ServerToken {
    static func loadOrCreate(in directory: URL) throws -> String {
        let url = directory.appending(path: "token")

        if let existing = try? String(contentsOf: url, encoding: .utf8) {
            let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }

        var bytes = [UInt8](repeating: 0, count: 24)
        for i in bytes.indices { bytes[i] = UInt8.random(in: .min ... .max) }
        let token = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        try token.write(to: url, atomically: true, encoding: .utf8)
        // The token is a credential; keep it owner-readable only.
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: url.path
        )
        return token
    }
}
