import Foundation

/// Which section of the Home tab a book belongs to. Not stored — always
/// *derived* from the book's `wantToRead` flag plus its sessions, so the shelf
/// can never drift out of sync with the session history.
enum Shelf: String, Codable, Sendable, CaseIterable, Hashable {
    case currentlyReading
    case wantToRead
    case finished
    case didNotFinish

    var title: String {
        switch self {
        case .currentlyReading: "Currently Reading"
        case .wantToRead:       "Want to Read"
        case .finished:         "Finished"
        case .didNotFinish:     "Did Not Finish"
        }
    }

    /// How many books a Home row draws before it defers to Library. Past this
    /// the row ends in a "See N more" button that opens the Library tab with
    /// this shelf's chip already lit — a sideways scroll of forty covers is a
    /// worse way to find a book than the list that exists for exactly that.
    static let homeLimit = 10

    // There was a `sections: [Shelf]` here, `[.finished, .wantToRead]`, fixing
    // what Home drew and in what order. It's a stored preference now —
    // `HomeLayout`, edited in `EditHomeView` — and `HomeLayout.default` is that
    // same list, so Home looks unchanged until the owner says otherwise.
    //
    // `allCases` order is unrelated to Home's and shouldn't be tuned for it.
}

extension LibrarySnapshot {
    /// Sessions for a book, newest first.
    func sessions(for bookID: UUID) -> [ReadingSession] {
        sessions.filter { $0.bookID == bookID }
            .sorted { $0.sortDate > $1.sortDate }
    }

    func activeSession(for bookID: UUID) -> ReadingSession? {
        sessions.first { $0.bookID == bookID && $0.isActive }
    }

    /// What a book **is** — the chip in Library, and the section it files under
    /// on Home. Derived purely from its sessions.
    ///
    /// Deliberately ignores `wantToRead`: wanting to read a book again doesn't
    /// un-finish it. Putting a finished book back on the to-read list is a
    /// *second*, orthogonal fact, and it's `isOnToReadList` that carries it —
    /// see the comment there for why this stopped being one-of-N.
    func shelf(for book: Book) -> Shelf {
        if activeSession(for: book.id) != nil { return .currentlyReading }
        guard let latest = sessions(for: book.id).first else { return .wantToRead }
        // Abandoned first. `isFinished` already excludes a DNF, but an
        // abandoned session now carries a finish date, so the two tests look
        // alike from the outside and the safe order is the one where a mistake
        // in either can't file a book you gave up on under Finished.
        if latest.didNotFinish { return .didNotFinish }
        if latest.isFinished { return .finished }
        return .wantToRead
    }

    /// Whether the book is queued to be read — which a **finished or abandoned
    /// book can also be**, and is the one place a book appears in two sections
    /// at once.
    ///
    /// Re-reading is normal, and a book you've read and want to read again is
    /// genuinely both things: still finished, and back on the list. Collapsing
    /// that into a single shelf meant re-adding a finished book erased that you'd
    /// read it, which is the wrong half to lose.
    func isOnToReadList(_ book: Book) -> Bool {
        // Being in the middle of it beats intending to start it.
        guard activeSession(for: book.id) == nil else { return false }
        // Never having opened it *is* wanting to read it. The flag on its own
        // isn't enough: deleting a book's only session leaves history empty with
        // the flag already cleared, and that book has to land somewhere.
        return book.wantToRead || !hasHistory(book.id)
    }

    /// Books to show under a section heading. Newest addition first.
    ///
    /// **Want to Read is a list, not a shelf** — it collects everything queued,
    /// including finished and abandoned books put back on it, which therefore
    /// appear here *and* under their own shelf. Every other section is exactly
    /// the books that shelf describes.
    func books(on shelf: Shelf) -> [Book] {
        let matching = shelf == .wantToRead
            ? books.filter { isOnToReadList($0) }
            : books.filter { self.shelf(for: $0) == shelf }
        return matching.sorted { $0.dateAdded > $1.dateAdded }
    }

    /// Library's list: the chip, then the search field, then A–Z.
    ///
    /// **A nil `shelf` means no filter, not no books.** That's what "no chip
    /// lit" has to mean — otherwise the screen opens empty and every book is
    /// hidden behind a tap.
    ///
    /// The chip goes through `books(on:)`, so it means exactly what the
    /// identically-named section means on Home. That carries one deliberate
    /// quirk: **Want to Read is a list, not a shelf**, so a finished book you've
    /// put back on it answers to *both* those chips — and its row still badges
    /// "Finished", because that's what it is.
    func books(shelf: Shelf?, matching query: String) -> [Book] {
        var matching = shelf.map { books(on: $0) } ?? books

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            matching = matching.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed)
                    || $0.authorLine.localizedCaseInsensitiveContains(trimmed)
            }
        }

        // `books(on:)` sorts by date added; Library wants A–Z.
        return matching.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    /// Books with an active session — the Currently Reading card(s) at the top
    /// of Home. Most recently started first.
    var currentlyReading: [Book] {
        books.filter { activeSession(for: $0.id) != nil }
            .sorted {
                let a = activeSession(for: $0.id)?.startDate ?? .distantPast
                let b = activeSession(for: $1.id)?.startDate ?? .distantPast
                return a > b
            }
    }

    func book(id: UUID) -> Book? { books.first { $0.id == id } }

    /// The shelved book that **is** this edition, if you already have it.
    ///
    /// Matched on Open Library's edition key, or on ISBN — the same printing is
    /// sometimes filed under two edition records, and an ISBN identifies one
    /// published edition by definition. Missing ids never match: a book added
    /// without an edition (the picker's load-error path) carries neither, and
    /// two unknowns aren't evidence of anything.
    func ownedEdition(key: String?, isbn: String?) -> Book? {
        books.first { book in
            if let key, book.editionKey == key { return true }
            if let isbn, !isbn.isEmpty, book.isbn == isbn { return true }
            return false
        }
    }

    /// Every shelved book belonging to this work, whichever edition.
    ///
    /// Owning two editions of one book is legitimate — a paperback you read and
    /// the hardback you own — so this exists to *warn*, not to block.
    func books(inWork workKey: String?) -> [Book] {
        guard let workKey else { return [] }
        return books.filter { $0.workKey == workKey }
    }

    /// True if this book has any session at all — drives the third state of
    /// the BookDetails button ("Start reading again").
    func hasHistory(_ bookID: UUID) -> Bool {
        sessions.contains { $0.bookID == bookID }
    }
}

/// One Home shelf, already trimmed to what the row draws.
///
/// Home shows the first `Shelf.homeLimit` books and hands the rest to Library
/// rather than scrolling forever sideways, so the row needs both halves: the
/// books to draw, and how many it left behind for the "See N more" button.
struct HomeShelf: Sendable {
    var books: [Book]
    /// Books on the shelf that Home isn't drawing. Zero when it fits.
    var overflow: Int
    /// The whole shelf's count — what the section header prints, so the number
    /// beside the title stays the truth and not the number of tiles.
    var total: Int

    var isEmpty: Bool { books.isEmpty }
}

extension LibrarySnapshot {
    /// What one Home row draws.
    ///
    /// Trimming happens here rather than in the view so the cut-off, the
    /// remainder, and the header's count can be exercised headlessly — the
    /// off-by-one between "10 shown" and "N more" is exactly the kind of thing
    /// a simulator hides until a shelf hits eleven books.
    func homeShelf(_ shelf: Shelf) -> HomeShelf {
        let all = books(on: shelf)
        return HomeShelf(
            books: Array(all.prefix(Shelf.homeLimit)),
            overflow: max(0, all.count - Shelf.homeLimit),
            total: all.count
        )
    }
}
