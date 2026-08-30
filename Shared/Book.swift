import Foundation

/// A book on the shelf — always a *specific edition* the user picked, not an
/// abstract work. Identity is our own UUID: many books have no ISBN (old
/// editions, audiobooks), so an external id can't be the primary key.
struct Book: Codable, Sendable, Identifiable, Hashable {
    var id: UUID
    var title: String
    var authors: [String]

    /// Free-form, exactly as Open Library gives it: "1985", "Jun 07, 2011",
    /// "2015-08-13". Deliberately **not** a `Date` — see CLAUDE.md.
    var publishedDate: String?
    var publisher: String?
    var blurb: String?
    var isbn: String?
    var pageCount: Int?

    /// Open Library cover id → `covers.openlibrary.org/b/id/<id>-L.jpg`.
    var coverID: Int?
    /// e.g. "/works/OL40879W" — the work this edition belongs to.
    var workKey: String?
    /// e.g. "/books/OL7358127M" — the specific edition.
    var editionKey: String?

    /// When the book was added to the library. Editable by design.
    var dateAdded: Date

    /// Explicit "I intend to read this" flag. Set on add, cleared when a
    /// session starts, and settable again later (the dropdown's "Want to read"
    /// on a finished book).
    ///
    /// It does **not** override the derived shelf: a finished book you want to
    /// read again is still finished. It puts the book on the to-read *list*
    /// alongside its shelf — see `isOnToReadList`.
    var wantToRead: Bool

    init(
        id: UUID = UUID(),
        title: String,
        authors: [String] = [],
        publishedDate: String? = nil,
        publisher: String? = nil,
        blurb: String? = nil,
        isbn: String? = nil,
        pageCount: Int? = nil,
        coverID: Int? = nil,
        workKey: String? = nil,
        editionKey: String? = nil,
        dateAdded: Date = Date(),
        wantToRead: Bool = true
    ) {
        self.id = id
        self.title = title
        self.authors = authors
        self.publishedDate = publishedDate
        self.publisher = publisher
        self.blurb = blurb
        self.isbn = isbn
        self.pageCount = pageCount
        self.coverID = coverID
        self.workKey = workKey
        self.editionKey = editionKey
        self.dateAdded = dateAdded
        self.wantToRead = wantToRead
    }

    var authorLine: String {
        authors.isEmpty ? "Unknown author" : authors.joined(separator: ", ")
    }

    /// Surname first — "Steinbeck, John".
    ///
    /// Home shows authors this way so that the name you actually scan by is the
    /// part that survives truncation; the given name is what gets cut.
    ///
    /// Multiple authors are separated by a **semicolon**, the bibliographic
    /// convention, because "Steinbeck, John, Ricketts, Edward" reads as four
    /// people.
    var authorLineSurnameFirst: String {
        guard !authors.isEmpty else { return "Unknown author" }
        return authors.map(Book.surnameFirst).joined(separator: "; ")
    }

    /// Lowercase nobiliary particles, which belong to the surname: splitting on
    /// the last space alone turns *Ursula K. Le Guin* into "Guin, Ursula K. Le"
    /// and *Vincent van Gogh* into "Gogh, Vincent van".
    private static let nameParticles: Set<String> = [
        "van", "von", "de", "del", "della", "di", "da", "dos", "du",
        "la", "le", "den", "der", "ten", "ter", "bin", "ibn", "al",
    ]

    /// Suffixes ride along with the surname rather than being mistaken for it.
    private static let nameSuffixes: Set<String> = [
        "jr", "sr", "ii", "iii", "iv", "phd", "md",
    ]

    /// "John Steinbeck" → "Steinbeck, John". Mononyms are returned untouched.
    static func surnameFirst(_ name: String) -> String {
        var parts = name.split(separator: " ").map(String.init)
        guard parts.count > 1 else { return name }

        func bare(_ token: String) -> String {
            token.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
        }

        // "Martin Luther King Jr." → "King Jr., Martin Luther". Guarded on
        // count so a two-token name can't be reduced to a bare suffix.
        var suffix: String?
        if parts.count > 2, let last = parts.last, nameSuffixes.contains(bare(last)) {
            suffix = parts.removeLast()
        }

        var surname = [parts.removeLast()]
        // Absorb particles leftward, but never the only remaining token —
        // something has to be left as the given name.
        while parts.count > 1, let candidate = parts.last, nameParticles.contains(bare(candidate)) {
            surname.insert(parts.removeLast(), at: 0)
        }

        var family = surname.joined(separator: " ")
        if let suffix { family += " \(suffix)" }

        let given = parts.joined(separator: " ")
        return given.isEmpty ? family : "\(family), \(given)"
    }

    /// Just the year, when we can find one in the free-form date string.
    var publishedYear: String? {
        guard let publishedDate else { return nil }
        let digits = publishedDate.split(whereSeparator: { !$0.isNumber })
        return digits.first(where: { $0.count == 4 }).map(String.init)
    }
}

extension Book {
    static func coverURL(id: Int?, size: CoverSize = .large) -> URL? {
        guard let id else { return nil }
        return URL(string: "https://covers.openlibrary.org/b/id/\(id)-\(size.rawValue).jpg")
    }

    var coverURL: URL? { Book.coverURL(id: coverID) }

    enum CoverSize: String, Sendable {
        case small = "S", medium = "M", large = "L"
    }
}
