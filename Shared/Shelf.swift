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

    /// Home tab order, below the Currently Reading card.
    ///
    /// **Did Not Finish is deliberately absent** — Home is for what you're
    /// reading and what's next, not a standing reminder of what you gave up on.
    /// Abandoned books are still reachable in the Library tab, which lists
    /// everything with its shelf badge.
    static let sections: [Shelf] = [.finished, .wantToRead]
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

    /// The shelf a book currently sits on.
    ///
    /// Precedence is deliberate: an **active session wins over everything**
    /// (you're reading it right now), then an explicit `wantToRead` (which is
    /// how "Read again → Want to read" pulls a finished book back onto the
    /// to-read shelf), and only then the most recent session's outcome.
    func shelf(for book: Book) -> Shelf {
        if activeSession(for: book.id) != nil { return .currentlyReading }
        if book.wantToRead { return .wantToRead }
        guard let latest = sessions(for: book.id).first else { return .wantToRead }
        if latest.isFinished { return .finished }
        if latest.didNotFinish { return .didNotFinish }
        return .wantToRead
    }

    func books(on shelf: Shelf) -> [Book] {
        books.filter { self.shelf(for: $0) == shelf }
            .sorted { $0.dateAdded > $1.dateAdded }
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

    /// True if this book has any session at all — drives the third state of
    /// the BookDetails button ("Read again").
    func hasHistory(_ bookID: UUID) -> Bool {
        sessions.contains { $0.bookID == bookID }
    }
}
