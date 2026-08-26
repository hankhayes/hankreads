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
    /// session starts, and settable again later ("Read again" → "Want to read").
    /// It *overrides* the derived shelf — see `Shelf`.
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
