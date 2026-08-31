import Foundation

/// The entire library: the shape of the on-device cache and of every backup file.
///
/// It's always the **whole thing**, never deltas. A lifetime of reading is a few
/// thousand rows — well under a megabyte of JSON — so anything cleverer would be
/// complexity for no gain. That was true when this was a sync wire format and
/// it's what makes a backup a single readable file now.
///
/// **`version: Int` was removed on 2026-08-31** along with the server that
/// bumped it. It never decided anything even then, and a backup is chosen by
/// hand from a list rather than adopted by comparing numbers. Files written
/// before that still carry the key; decoding ignores it.
struct LibrarySnapshot: Codable, Sendable, Equatable {
    var books: [Book]
    var sessions: [ReadingSession]

    init(books: [Book] = [], sessions: [ReadingSession] = []) {
        self.books = books
        self.sessions = sessions
    }

    static let empty = LibrarySnapshot()
}

/// A single change to the library.
///
/// It survived the server's retirement because it was never really about the
/// wire: `apply` is the one place library state changes, and routing every edit
/// through a named case is what keeps `LibraryStore`'s actions honest about
/// exactly what each one touches.
enum Mutation: Sendable, Equatable {
    case upsertBook(Book)
    case deleteBook(UUID)
    case upsertSession(ReadingSession)
    case deleteSession(UUID)
}

// Hand-written Codable rather than the synthesized version: the compiler's
// encoding for enums-with-payloads is `{"upsertBook":{"_0":{…}}}`, which is
// miserable to read in a log or poke at with curl. This gives a flat, obvious
// `{"kind":"upsertBook","book":{…}}`.
extension Mutation: Codable {
    private enum CodingKeys: String, CodingKey { case kind, book, session, id }

    private enum Kind: String, Codable {
        case upsertBook, deleteBook, upsertSession, deleteSession
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .upsertBook(let b):
            try c.encode(Kind.upsertBook, forKey: .kind)
            try c.encode(b, forKey: .book)
        case .deleteBook(let id):
            try c.encode(Kind.deleteBook, forKey: .kind)
            try c.encode(id, forKey: .id)
        case .upsertSession(let s):
            try c.encode(Kind.upsertSession, forKey: .kind)
            try c.encode(s, forKey: .session)
        case .deleteSession(let id):
            try c.encode(Kind.deleteSession, forKey: .kind)
            try c.encode(id, forKey: .id)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .kind) {
        case .upsertBook:    self = .upsertBook(try c.decode(Book.self, forKey: .book))
        case .deleteBook:    self = .deleteBook(try c.decode(UUID.self, forKey: .id))
        case .upsertSession: self = .upsertSession(try c.decode(ReadingSession.self, forKey: .session))
        case .deleteSession: self = .deleteSession(try c.decode(UUID.self, forKey: .id))
        }
    }
}

extension LibrarySnapshot {
    /// Applies one mutation in place. The **single** place library state
    /// changes.
    mutating func apply(_ mutation: Mutation) {
        switch mutation {
        case .upsertBook(let book):
            if let i = books.firstIndex(where: { $0.id == book.id }) {
                books[i] = book
            } else {
                books.append(book)
            }

        case .deleteBook(let id):
            books.removeAll { $0.id == id }
            // Sessions are meaningless without their book.
            sessions.removeAll { $0.bookID == id }

        case .upsertSession(let session):
            if let i = sessions.firstIndex(where: { $0.id == session.id }) {
                sessions[i] = session
            } else {
                sessions.append(session)
            }

        case .deleteSession(let id):
            sessions.removeAll { $0.id == id }
        }
    }

    mutating func apply(_ mutations: [Mutation]) {
        for m in mutations { apply(m) }
    }
}

/// How the library is written to disk — the local cache, and every backup file.
///
/// Named for the sync protocol it was built for; kept under that name because
/// **backups written before the server was retired must still decode**, and the
/// settings here are exactly what makes that true.
enum WireFormat {
    /// ISO-8601, which is the reason a backup taken a year ago still reads
    /// correctly today. It carries whole seconds, so a round trip floors every
    /// date — irrelevant for a log displayed to the day, but it does mean a
    /// restore is second-accurate rather than exact.
    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
