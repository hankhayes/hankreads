import Foundation

/// What a book offers you, derived **purely from session history** — nothing
/// about this is stored.
///
/// **Lifted out of `BookActionButton` so the long-press menu can offer the same
/// things.** Two menus deriving "what can I do to this book" independently is
/// how they drift apart, and the rules here are subtle enough (see `alternates`)
/// that the second copy would be the wrong one.
struct BookAction {
    let shelf: Shelf
    let hasHistory: Bool
    let onToReadList: Bool

    init(shelf: Shelf, hasHistory: Bool, onToReadList: Bool) {
        self.shelf = shelf
        self.hasHistory = hasHistory
        self.onToReadList = onToReadList
    }

    /// Everything known about a book, read out of the snapshot.
    init(bookID: UUID, in snapshot: LibrarySnapshot) {
        let book = snapshot.book(id: bookID)
        shelf = book.map(snapshot.shelf(for:)) ?? .wantToRead
        hasHistory = snapshot.hasHistory(bookID)
        onToReadList = book.map(snapshot.isOnToReadList) ?? false
    }

    var primary: BookActionOption {
        if shelf == .currentlyReading { return .finished }
        return hasHistory ? .readAgain : .startReading
    }

    var alternates: [BookActionOption] {
        // Two ways out of a book you're reading, and they say different
        // things: one records that you gave up on it, the other that you
        // never really began.
        if shelf == .currentlyReading { return [.didNotFinish, .moveBackToWantToRead] }
        // Already queued, so "Want to read" would be a button that does
        // nothing. What's left to say is that you've read it — which the
        // primary action, which starts a *new* session, doesn't cover.
        if onToReadList {
            // The two queued cases share no options at all, because history
            // is exactly what each one turns on.
            //
            // "Already read" exists to log a read we have no record of — so
            // it's meaningless on a book that already carries a finished or
            // abandoned session, where all it could add is a second, dateless
            // one alongside the real thing.
            //
            // Taking it off the list is the reverse: only offered where the
            // book would land somewhere. One with no sessions is queued by
            // definition (`isOnToReadList`), so clearing the flag would put it
            // straight back and the item would do nothing.
            return hasHistory ? [.removeFromWantToRead] : [.alreadyRead]
        }
        return [.wantToRead]
    }

}

/// **Sentence case throughout, including inside the quotes.** A quoted shelf
/// name is written "Want to read", not "Want to Read" as `Shelf.title` has it —
/// so the label deliberately doesn't match the chip and section header letter
/// for letter. That's the chosen trade: consistent labels beat labels that
/// quote another view's capitalisation.
enum BookActionOption: Hashable, CaseIterable {
    case startReading, finished, readAgain
    case wantToRead, alreadyRead, didNotFinish
    case moveBackToWantToRead, removeFromWantToRead

    var label: String {
        switch self {
        case .startReading:  "Start reading"
        case .finished:      "I'm finished"
        // "Read again" (2026-11-04, the owner's wording; "Re-read" was tried
        // first and taken back). It was "Start reading again", which mirrored
        // `.startReading` but was the longest label in the split button.
        case .readAgain:     "Read again"
        // Only ever offered on a book with a finished or abandoned session
        // behind it — see `alternates` — so it can name the shelf outright
        // without ever reading as "you want to read this", which is the wrong
        // tense for a book you've already read.
        case .wantToRead:    #"Mark as "Want to read""#
        case .alreadyRead:   "Already read"
        // Names the shelf it lands on, rather than describing the act of
        // putting it down — "Stop reading" read as a pause, which is not what
        // this records.
        case .didNotFinish:  #"Mark as "Did not finish""#
        // "Move back", not "Mark as" like its two siblings: this one undoes
        // something rather than recording something, and the wording is the
        // only warning that the current session goes with it.
        case .moveBackToWantToRead: #"Move back to "Want to read""#
        // Names the *list*, not the library — this only unqueues the book. Its
        // shelf, its sessions and its rating all stay exactly as they are;
        // "Remove from Library" is the one that takes things away.
        case .removeFromWantToRead: #"Remove from "Want to read""#
        }
    }

    /// An SF Symbol, for the long-press menu — a context menu reads as
    /// unfinished without one. The split button's dropdown shows labels only,
    /// so it ignores these.
    var symbol: String {
        switch self {
        case .startReading, .readAgain: "book"
        case .finished:                 "checkmark.circle"
        case .wantToRead:               "bookmark"
        case .alreadyRead:              "checkmark.circle.badge.questionmark"
        case .didNotFinish:             "pause.circle"
        case .moveBackToWantToRead:     "arrow.uturn.backward"
        case .removeFromWantToRead:     "bookmark.slash"
        }
    }
}

/// What the caller has to do after an option is chosen.
///
/// **Two of the eight options write nothing and open a sheet instead** — see
/// the cases. Returning that rather than presenting it here is what lets the
/// split button and the long-press menu share this: they host their sheets in
/// different places, but the decision is the same.
enum BookActionOutcome: Equatable {
    /// Applied to the store already; nothing left to do.
    case done
    /// Opens the finish sheet. Nothing is written until its Save — which is
    /// also how "Already read" logs a past reading.
    case finish(ReadingSession)
    /// Opens the abandon sheet. Same contract: cancelling leaves the book as it
    /// was.
    case abandon(ReadingSession)
    /// The option didn't apply to this book — a stale menu, or a book deleted
    /// under it.
    case unavailable
}

extension LibraryStore {
    /// Carries out one of the options, or says which sheet the caller should
    /// open.
    func perform(_ option: BookActionOption, on bookID: UUID) -> BookActionOutcome {
        guard let book = snapshot.book(id: bookID) else { return .unavailable }
        let active = snapshot.activeSession(for: bookID)

        switch option {
        case .startReading, .readAgain:
            startReading(book)
            return .done

        case .finished:
            guard let active else { return .unavailable }
            return .finish(active)

        case .didNotFinish:
            guard let active else { return .unavailable }
            return .abandon(active)

        case .wantToRead:
            setWantToRead(book, true)
            return .done

        case .removeFromWantToRead:
            // Just the flag. The book's shelf comes from its sessions, which
            // this doesn't touch, so it drops off the list and stays put
            // everywhere else.
            setWantToRead(book, false)
            return .done

        case .moveBackToWantToRead:
            // No sheet: there's nothing to ask about, unlike finishing or
            // abandoning. The session is thrown away rather than recorded.
            moveBackToWantToRead(book)
            return .done

        case .alreadyRead:
            // Nothing is written yet: the sheet's Save is what logs it, so
            // closing the sheet leaves the book exactly as it was.
            return .finish(alreadyReadSession(for: book))
        }
    }
}
