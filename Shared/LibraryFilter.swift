import Foundation

/// Everything the Library screen is filtering by, in one value.
///
/// The three used to be three separate `@State`s threaded from `RootView` as
/// three bindings, which made "show me exactly this shelf" — Home's *See N
/// more* — a three-line operation that was wrong if you forgot one of them.
/// `showing(_:)` is that operation, and it can't forget.
struct LibraryFilter: Equatable, Sendable {
    /// The lit shelf chip. **Nil means every shelf, not none** — see
    /// `books(matching:)`.
    var shelf: Shelf?

    /// The year chip. Nil is "All years".
    ///
    /// **Only meaningful alongside `.finished`** — the chip is a sub-filter of
    /// that shelf and is hidden the rest of the time. `select(_:)` is what keeps
    /// that true; nothing else should assign `shelf` directly.
    var year: Int?

    var query: String = ""

    /// Whether the year chip is on screen. It rides with Finished and only
    /// Finished: "books I finished in 2025" is a question, "books I want to read
    /// in 2025" isn't one this data can answer.
    var offersYear: Bool { shelf == .finished }

    /// Lighting or clearing a shelf chip.
    ///
    /// **Clearing the year is the point.** Moving from Finished to another chip
    /// hides the year chip, and a filter still narrowing to 2025 with no visible
    /// control to say so is the kind of thing you'd chase for a while. Keeping
    /// the rule here rather than in the view means the two can't drift.
    mutating func select(_ shelf: Shelf?) {
        self.shelf = shelf
        if !offersYear { year = nil }
    }

    /// What Home's "See N more" opens: this shelf, whole, with any year and any
    /// leftover search cleared.
    static func showing(_ shelf: Shelf) -> LibraryFilter { LibraryFilter(shelf: shelf) }

    /// What tapping an author on a book's page opens — see `AuthorLink`.
    ///
    /// **No shelf**, deliberately: everything by one author spans Finished,
    /// Want to Read and the one you gave up on, and landing on a chip would
    /// hide most of the answer.
    ///
    /// It's the ordinary search field doing the work, which is why this is
    /// `searching` and not a filter *by* author. Two consequences, both wanted:
    /// the name is visible and editable rather than a mode you have to find
    /// your way out of, and it matches titles too, so tapping "Hannah Arendt"
    /// also turns up a biography of her.
    static func searching(author name: String) -> LibraryFilter {
        LibraryFilter(query: name)
    }

    /// The line under the list saying how much of the library this filter left:
    /// "10 books", "1 book".
    ///
    /// Here rather than in the view for the singular. "1 books" is the kind of
    /// thing that ships and then sits there, because the only way to see it is
    /// to filter down to exactly one — and every fixture has more than one.
    ///
    /// Spelled out rather than `^[\(count) book](inflect: true)`: the inflection
    /// syntax is the platform's answer and would be right in a localised app,
    /// but it resolves through the string catalogue at runtime, so what it does
    /// in an app with no localisation at all can't be checked here. This can.
    static func countLabel(_ count: Int) -> String {
        // `formatted()`, so a four-figure library reads "1,000 books". The
        // grouping that makes a *year* read "2,026" is what you want on a count.
        count == 1 ? "1 book" : "\(count.formatted()) books"
    }
}

/// How Library orders what the filter left — the **Sort** chip (added
/// 2026-09-08).
///
/// **Separate from `LibraryFilter`, not a fourth field on it.** The filter is
/// *which books*, and it gets replaced wholesale from outside: Home's *See N
/// more* builds a fresh one, and a sort order that vanished because you jumped
/// in from Home would be a preference that quietly resets. This is stored
/// instead — `@AppStorage`, like `LibraryRowStyle` — because it's a way of
/// reading a list, not part of the question being asked of it.
enum LibrarySort: String, CaseIterable, Sendable {
    /// Whatever the shelf sorts by — see `ordered(_:on:finishedIn:)`. Newest
    /// first everywhere, by finish date on Finished and date added elsewhere.
    case standard
    case author

    /// **Sentence case, like the status menu's entries** (`Shelf.filterTitle`),
    /// since these are choices in a dropdown too.
    var label: String {
        switch self {
        case .standard: "Default"
        // An en dash, and A–Z spelled out: the direction is the whole content
        // of the choice, and there is deliberately no Z–A.
        case .author:   "Author A–Z"
        }
    }

    static let storageKey = "librarySort"
}

extension LibrarySnapshot {
    /// Library's list: the chips, then the search field, then newest first.
    ///
    /// **A nil `shelf` means no filter, not no books.** That's what "no chip
    /// lit" has to mean — otherwise the screen opens empty and every book is
    /// hidden behind a tap. Same for a nil `year`.
    ///
    /// The shelf chip goes through `books(on:)`, so it means exactly what the
    /// identically-named section means on Home. That carries one deliberate
    /// quirk: **Want to Read is a list, not a shelf**, so a finished book you've
    /// put back on it answers to *both* those chips — and its row still badges
    /// "Finished", because that's what it is.
    ///
    /// **`sortedBy` defaults to `.standard`**, so the callers that don't care —
    /// every one but Library — read exactly as they did before the sort chip
    /// existed.
    func books(matching filter: LibraryFilter, sortedBy sort: LibrarySort = .standard) -> [Book] {
        var matching = filter.shelf.map { books(on: $0) } ?? books

        if let year = filter.year {
            matching = matching.filter { finishedYears(of: $0.id).contains(year) }
        }

        let trimmed = filter.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            matching = matching.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed)
                    || $0.authorLine.localizedCaseInsensitiveContains(trimmed)
            }
        }

        // **Most recent at the top**, matching Home's rows — the book you just
        // added is the one you're most likely to be looking for, and a library
        // that reorders itself alphabetically as it grows never settles.
        //
        // *Which* date that is belongs to the shelf, not to this function: see
        // `ordered(_:on:finishedIn:)`, where Finished sorts by finish date and
        // everything else by date added. Sorted here rather than left to
        // `books(on:)` because a nil shelf never goes through it, so this is the
        // only path every chip state shares — and the year is passed through so
        // a re-read book sorts by the reading you're actually looking at.
        switch sort {
        case .standard: return ordered(matching, on: filter.shelf, finishedIn: filter.year)
        case .author:   return byAuthor(matching)
        }
    }

    /// A–Z by author, **surname first** — Steinbeck under S, not under J.
    ///
    /// Sorted through `authorLineSurnameFirst`, which is Home's own display
    /// form and already knows that *Le Guin* and *van Gogh* keep their
    /// particles. Sorting the raw line would file the library by first name,
    /// which is not what anyone means by alphabetical by author — but note the
    /// Library row still *prints* the given name first, so the eye sees "John"
    /// at the head of a row filed under S.
    ///
    /// **Title breaks the tie**, so one author's books come out in a stable,
    /// readable order rather than by whenever each was added. Books with no
    /// author sort under `Book.unknownAuthor` and land together, which is the
    /// honest place for them.
    private func byAuthor(_ books: [Book]) -> [Book] {
        books.sorted {
            let order = $0.authorLineSurnameFirst
                .localizedCaseInsensitiveCompare($1.authorLineSurnameFirst)
            return order == .orderedSame
                ? $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                : order == .orderedAscending
        }
    }

    /// The years offered by the year chip: every year you **finished** a book,
    /// newest first, and only years an existing book can answer for — a year
    /// whose sessions all belong to deleted books would be a menu entry that
    /// filters to nothing.
    ///
    /// **`isFinished`, not a raw finish date.** An abandoned session carries an
    /// end date too (2026-08-30), and since the chip only ever narrows the
    /// Finished shelf, a year offered on the strength of a DNF would filter to
    /// nothing — which is exactly what this list exists to prevent. It was
    /// briefly wider, back when the chip stood on its own.
    var finishedYears: [Int] {
        let shelved = Set(books.map(\.id))
        let years = sessions.lazy
            .filter { shelved.contains($0.bookID) && $0.isFinished }
            .compactMap { $0.finishDate.map(Self.year) }
        return Set(years).sorted(by: >)
    }

    /// Every year this book was finished in. **A set, not a date** — a book read
    /// twice belongs to both years and appears under both, which is the whole
    /// reason this is per-session rather than per-book.
    func finishedYears(of bookID: UUID) -> Set<Int> {
        Set(sessions.lazy
            .filter { $0.bookID == bookID && $0.isFinished }
            .compactMap { $0.finishDate.map(Self.year) })
    }

    /// One definition of what year a date falls in, shared with the shelf
    /// ordering in `Shelf.swift` — which is why it isn't private.
    static func year(of date: Date) -> Int {
        Calendar.current.component(.year, from: date)
    }
}
