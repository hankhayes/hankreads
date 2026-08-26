import Foundation

/// The entire library, and the wire format between phone and server.
///
/// We always ship the **whole thing** rather than deltas. A lifetime of reading
/// is a few thousand rows — well under a megabyte of JSON — so delta sync would
/// be pure complexity for no gain.
struct LibrarySnapshot: Codable, Sendable, Equatable {
    /// Monotonic, bumped by the server on every accepted write. The phone uses
    /// it only to tell "the server has something I don't" — it is never
    /// computed client-side.
    var version: Int
    var books: [Book]
    var sessions: [ReadingSession]

    init(version: Int = 0, books: [Book] = [], sessions: [ReadingSession] = []) {
        self.version = version
        self.books = books
        self.sessions = sessions
    }

    static let empty = LibrarySnapshot()
}

/// A single change to the library. The phone queues these in an outbox while
/// offline and replays them in order; the server applies them in the order
/// received. One user on one device means genuine conflicts can't really
/// happen, so last-write-wins is sufficient and honest.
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
    /// changes — the server calls it on the canonical copy, and the phone calls
    /// it on its cache for an immediate optimistic update. Both sides staying
    /// on this one function is what keeps them agreeing.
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

/// `POST /sync` request body.
struct SyncRequest: Codable, Sendable {
    var since: Int
    var mutations: [Mutation]

    init(since: Int, mutations: [Mutation] = []) {
        self.since = since
        self.mutations = mutations
    }
}

/// `POST /sync` response: always the full canonical library after the
/// mutations were applied.
struct SyncResponse: Codable, Sendable {
    var snapshot: LibrarySnapshot
}

enum WireFormat {
    /// Both ends must agree on date encoding or every sync silently corrupts
    /// timestamps. ISO-8601 is the house format.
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
