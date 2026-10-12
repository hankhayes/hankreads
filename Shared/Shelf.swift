import Foundation

/// A section of the Home tab, and a chip in Library.
///
/// **Four of these are derived, two are not.** `currentlyReading`, `finished`
/// and `didNotFinish` come from session history alone, so they can't drift out
/// of sync with it, and `wantToRead` is history plus a flag. `owned` and
/// `unowned` (added 2026-09-07) read a flag and nothing else — see `Book.owned`.
///
/// What they all have in common is the only thing this type promises: **a name
/// and a set of books**. Nothing here says a book belongs to exactly one, and
/// three of them overlap by design — see `books(on:)`.
enum Shelf: String, Codable, Sendable, CaseIterable, Hashable {
    case currentlyReading
    case wantToRead
    case finished
    case didNotFinish
    /// Appended rather than slotted next to their siblings: `allCases` order is
    /// where `HomeLayout` puts shelves it has never seen, and the end of the
    /// list is where a new one does the least harm to a layout you arranged.
    case owned
    case unowned

    var title: String {
        switch self {
        case .currentlyReading: "Currently Reading"
        case .wantToRead:       "Want to Read"
        case .finished:         "Finished"
        case .didNotFinish:     "Did Not Finish"
        case .owned:            "Owned"
        case .unowned:          "Unowned"
        }
    }

    /// The same name, sentence-cased, for Library's status picker.
    ///
    /// **A menu isn't a heading.** `title` is a section title on Home and a
    /// label on a chip, where Title Case is right; inside a dropdown these read
    /// as choices in a sentence — "Any status", "Want to read" — and the two
    /// casings can't be the same string. Only the two-word shelves differ, so
    /// everything else falls through to `title` and can't drift from it.
    var filterTitle: String {
        switch self {
        case .wantToRead:   "Want to read"
        case .didNotFinish: "Did not finish"
        default:            title
        }
    }

    /// The three shelves behind Library's **status** chip — one dropdown, not
    /// three toggles (changed 2026-09-08).
    ///
    /// They were three chips, and a chip each said something untrue about them:
    /// that you might light two at once. A book is on exactly one of these —
    /// `shelf(for:)` returns one answer — so the row spent three quarters of
    /// its width offering combinations that don't exist. One chip reading
    /// "Any status" until you narrow it says the same thing in a quarter of the
    /// space, and leaves room for the flag chips beside it.
    ///
    /// **Finished leads**, because it's the one you filter by most and the only
    /// one the year chip attaches to. **Currently Reading isn't here at all**
    /// (removed 2026-09-04): it's the hero card at the top of Home, so the books
    /// in it are never more than a tap away.
    static let statusFilters: [Shelf] = [.finished, .wantToRead, .didNotFinish]

    /// The shelves Library still draws as plain chips, after the status three
    /// moved into the dropdown.
    ///
    /// **Owned and Unowned stay chips because they're a different question.**
    /// They cut across the statuses rather than competing with them — you can
    /// own a book you didn't finish — so they'd be wrong inside a menu whose
    /// other entries are mutually exclusive with each other and with them.
    ///
    /// They're also here because Home's rows need somewhere to land
    /// (2026-09-07): a row past `homeLimit` ends in *See N more*, which opens
    /// Library with that shelf's chip lit, and a chip that doesn't exist can't
    /// light. The status three answer that the same way now — the dropdown
    /// shows what it's narrowed to.
    ///
    /// Deliberately not `allCases` — that order belongs to `HomeLayout`, and
    /// tying the two together means tuning one silently rearranges the other.
    static let libraryChips: [Shelf] = [.owned, .unowned]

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

    /// Books to show under a section heading, in the order the shelf sorts them.
    ///
    /// **Three of these are lists, not shelves.** Want to Read collects
    /// everything queued, including finished and abandoned books put back on
    /// it; Owned and Unowned partition the whole library by a flag that has
    /// nothing to do with reading. All three therefore overlap the derived
    /// shelves — a book appears under Finished *and* under Owned, because it is
    /// both — and only the derived four are mutually exclusive.
    ///
    /// Owned and Unowned do partition each other exactly, which is the one
    /// place in here where two sections can't both hold the same book.
    func books(on shelf: Shelf) -> [Book] {
        let matching = switch shelf {
        case .wantToRead: books.filter { isOnToReadList($0) }
        case .owned:      books.filter(\.owned)
        case .unowned:    books.filter { !$0.owned }
        default:          books.filter { self.shelf(for: $0) == shelf }
        }
        return ordered(matching, on: shelf)
    }

    /// **Finished sorts by when you finished, everything else by when it was
    /// added** (changed 2026-09-06). Newest first either way.
    ///
    /// Date added is the wrong key for that one shelf and only that one. Adding
    /// a book and finishing it are the same afternoon for something you bought
    /// to read now, but they're years apart for a book that sat on the list, and
    /// decades apart for one added through *"I've already read this"* — which
    /// stamps today. Sorted by date added, the shelf that answers "what have I
    /// read lately" put a 1997 read at the top because you shelved it on Tuesday.
    ///
    /// Every other shelf keeps `dateAdded`, because it's the only date they
    /// have: Want to Read has no finish date by definition, and Currently
    /// Reading has one only once it stops being current.
    ///
    /// One function so **Home's row and Library's chip can't drift** — they show
    /// the same shelf and have to agree on its order.
    func ordered(_ books: [Book], on shelf: Shelf?, finishedIn year: Int? = nil) -> [Book] {
        books.sorted {
            let a = orderingDate($0, on: shelf, in: year)
            let b = orderingDate($1, on: shelf, in: year)
            // Title breaks a tie: two books added in the same second (a restore,
            // an import) would otherwise come back in whatever order the file
            // happened to hold.
            return a == b
                ? $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                : a > b
        }
    }

    /// The date one book sorts by on a given shelf.
    ///
    /// Falls back to `dateAdded` when there's no finish date to use, which
    /// `shelf(for:)` says can't happen on Finished — a book only lands there on
    /// the strength of a finished session, and `isFinished` requires the date.
    /// The fallback is here so a book restored from a half-written backup sorts
    /// somewhere sensible instead of pinning itself to the top of the list.
    private func orderingDate(_ book: Book, on shelf: Shelf?, in year: Int?) -> Date {
        guard shelf == .finished, let finished = lastFinished(book.id, in: year) else {
            return book.dateAdded
        }
        return finished
    }

    /// When this book was last finished — **within one year, when the year chip
    /// is narrowing to it**.
    ///
    /// The year argument is the whole reason this takes one. A book read in 2022
    /// and again in 2026 belongs to both years (see `finishedYears(of:)`), and
    /// under the 2022 chip it has to sort by its *2022* reading. Using the later
    /// date would push it to the top of a list of 2022 on the strength of a date
    /// that isn't in 2022 and isn't on screen.
    func lastFinished(_ bookID: UUID, in year: Int? = nil) -> Date? {
        sessions.lazy
            .filter { $0.bookID == bookID && $0.isFinished }
            .compactMap(\.finishDate)
            .filter { year == nil || LibrarySnapshot.year(of: $0) == year }
            .max()
    }

    // Library's own query moved to `LibraryFilter.swift` when the year chip
    // arrived and the three filters became one value: `books(matching:)`.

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
