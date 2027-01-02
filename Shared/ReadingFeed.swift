import Foundation

/// What the website shows: the books you finished most recently, and what
/// you're reading now (added 2026-12-18). `WebsitePublisher` puts it in a GitHub
/// gist; the site fetches it from there.
///
/// **More than ISBNs, on purpose.** An ISBN alone would make the site look every
/// book up at view time, and Open Library's lookups by ISBN are slow, sometimes
/// missing, and its covers-by-ISBN route is rate-limited. Title, authors and the
/// cover id are already on the phone, so the site gets them ready to draw and
/// makes no request except for cover images, by id.
///
/// **Never ratings, reviews or DNFs.** Nothing here says what you thought of a
/// book or what you gave up on; publishing that is a decision, not a default.
struct ReadingFeed: Codable, Sendable, Equatable {
    struct Entry: Codable, Sendable, Equatable {
        var title: String
        var authors: [String]
        var isbn: String?
        /// Open Library's medium cover (about 180 px wide). Swap `-M.jpg` for
        /// `-L.jpg` on the site for a bigger one.
        var cover: String?
        /// The edition's page on Open Library, or the work's when there's no
        /// edition key.
        var link: String?
        /// `yyyy-MM-dd` in the phone's calendar — the day, which is all the app
        /// shows. Only `reading` entries have `started`, only `finished`
        /// entries have `finished`; synthesized encoding omits a nil.
        var started: String?
        var finished: String?
    }

    var reading: [Entry]
    var finished: [Entry]

    /// How many finished books are published. Recent, not the whole history.
    static let finishedLimit = 20

    /// Nothing to publish. Publishing this would empty the list on the site,
    /// which is what a fresh install would do before a restore — so Settings
    /// won't.
    var isEmpty: Bool { reading.isEmpty && finished.isEmpty }

    /// Pretty-printed with sorted keys: it's read by a person on the gist's page,
    /// and an unchanged library encodes to identical bytes, so republishing
    /// it leaves no new revision. `withoutEscapingSlashes` keeps the URLs
    /// readable.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// A date as `yyyy-MM-dd`, in the phone's calendar. Built from components,
    /// not a `DateFormatter`, which isn't `Sendable`.
    static func day(_ date: Date?, calendar: Calendar = .current) -> String? {
        guard let date else { return nil }
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = c.year, let month = c.month, let day = c.day else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}

extension LibrarySnapshot {
    /// The website's feed, derived from the snapshot.
    ///
    /// **Built from the app's own shelves**, not a parallel query: `finished` is
    /// the Finished shelf in its own order (newest finish first), so the site
    /// and the app agree. A book you finished and have started again is under
    /// `reading`, as it's under Currently Reading on Home.
    var readingFeed: ReadingFeed {
        ReadingFeed(
            reading: currentlyReading.map { book in
                feedEntry(book, started: activeSession(for: book.id)?.startDate)
            },
            finished: books(on: .finished).prefix(ReadingFeed.finishedLimit).map { book in
                feedEntry(book, finished: lastFinished(book.id))
            }
        )
    }

    private func feedEntry(_ book: Book, started: Date? = nil, finished: Date? = nil) -> ReadingFeed.Entry {
        ReadingFeed.Entry(
            title: book.title,
            authors: book.authors,
            isbn: book.isbn,
            cover: Book.coverURL(id: book.coverID, size: .medium)?.absoluteString,
            link: (book.editionKey ?? book.workKey).map { "https://openlibrary.org\($0)" },
            started: ReadingFeed.day(started),
            finished: ReadingFeed.day(finished)
        )
    }
}
