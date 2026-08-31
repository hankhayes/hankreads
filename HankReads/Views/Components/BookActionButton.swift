import SwiftUI

/// The split button that drives a book's reading state: a primary action plus a
/// chevron opening the alternates.
///
/// Its three states come straight from the spec and are derived **purely from
/// session history** (see `Action`) — nothing about them is stored.
///
/// Owns the finish/abandon sheets itself, so anywhere it's dropped in gets the
/// full flow without wiring state through the host view. It reads the book back
/// out of the store on every render rather than trusting the passed-in copy,
/// which would go stale the moment an action changed it.
struct BookActionButton: View {
    let bookID: UUID

    @Environment(LibraryStore.self) private var store

    @State private var finishing: ReadingSession?
    @State private var abandoning: ReadingSession?

    private var book: Book? { store.snapshot.book(id: bookID) }
    private var activeSession: ReadingSession? { store.snapshot.activeSession(for: bookID) }
    private var sessions: [ReadingSession] { store.snapshot.sessions(for: bookID) }

    /// Plain glass, shared by the button and its chevron so the pair reads as
    /// one control.
    private static let buttonGlass: Glass = .regular

    /// Matches the height of a `.controlSize(.regular)` glass button, so the
    /// chevron sits level with the button rather than floating.
    private static let chevronSide: CGFloat = 34

    var body: some View {
        if let book {
            let action = Action(
                shelf: store.snapshot.shelf(for: book),
                hasHistory: !sessions.isEmpty,
                onToReadList: store.snapshot.isOnToReadList(book)
            )

            HStack(spacing: 6) {
                Button {
                    perform(action.primary, book: book)
                } label: {
                    Text(action.primary.label)
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass(Self.buttonGlass))

                // `Menu` is styled by `MenuStyle`, **not** `ButtonStyle` — a
                // `.buttonStyle(.glass(…))` here is silently ignored, which is
                // why the chevron stayed unstyled while the button beside it
                // didn't. Applying the material straight to the label works.
                Menu {
                    ForEach(action.alternates, id: \.self) { option in
                        Button(option.label) { perform(option, book: book) }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        // Square frame sized to a regular glass button's
                        // height, so the pair lines up.
                        .frame(width: Self.chevronSide, height: Self.chevronSide)
                        .glassEffect(Self.buttonGlass, in: .circle)
                }
                // A menu colours its label with the tint, which overrides the
                // `foregroundStyle` above and leaves the chevron accent-blue.
                // `.primary` is the black/white label colour, so it also stays
                // legible in dark mode.
                .tint(.primary)

                // Sized to their content and left-aligned rather than stretched
                // across the width.
                Spacer(minLength: 0)
            }
            .controlSize(.regular)
            .sheet(item: $finishing) { FinishSessionSheet(session: $0) }
            .sheet(item: $abandoning) { AbandonSessionSheet(session: $0) }
        }
    }

    /// The three states from the spec, and what each offers.
    ///
    /// Keyed on the shelf *and* on whether the book is queued to read, because
    /// those are independent: a finished book can also be back on the to-read
    /// list, and the menu must not offer to put it there a second time.
    private struct Action {
        let shelf: Shelf
        let hasHistory: Bool
        let onToReadList: Bool

        var primary: Option {
            if shelf == .currentlyReading { return .finished }
            return hasHistory ? .readAgain : .startReading
        }

        var alternates: [Option] {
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
                // abandoned session, where all it could add is a second,
                // dateless one alongside the real thing.
                //
                // Taking it off the list is the reverse: only offered where the
                // book would land somewhere. One with no sessions is queued by
                // definition (`isOnToReadList`), so clearing the flag would put
                // it straight back and the item would do nothing.
                return hasHistory ? [.removeFromWantToRead] : [.alreadyRead]
            }
            return [.wantToRead]
        }
    }

    /// **Sentence case throughout, including inside the quotes.** A quoted shelf
    /// name is written "Want to read", not "Want to Read" as `Shelf.title` has
    /// it — so the label deliberately doesn't match the chip and section header
    /// letter for letter. That's the chosen trade: consistent labels beat labels
    /// that quote another view's capitalisation.
    private enum Option: Hashable {
        case startReading, finished, readAgain
        case wantToRead, alreadyRead, didNotFinish
        case moveBackToWantToRead, removeFromWantToRead

        var label: String {
            switch self {
            case .startReading:  "Start reading"
            case .finished:      "I'm finished"
            // "Start reading again", not "Read again": it starts a session, the
            // same as `.startReading` does, and shares its wording so the pair
            // reads as one action with and without history behind it.
            case .readAgain:     "Start reading again"
            // Only ever offered on a book with a finished or abandoned session
            // behind it — see `alternates` — so it can name the shelf outright
            // without ever reading as "you want to read this", which is the
            // wrong tense for a book you've already read.
            case .wantToRead:    #"Mark as "Want to read""#
            case .alreadyRead:   "Already read"
            // Names the shelf it lands on, rather than describing the act of
            // putting it down — "Stop reading" read as a pause, which is not
            // what this records.
            case .didNotFinish:  #"Mark as "Did not finish""#
            // "Move back", not "Mark as" like its two siblings: this one undoes
            // something rather than recording something, and the wording is the
            // only warning that the current session goes with it.
            case .moveBackToWantToRead: #"Move back to "Want to read""#
            // Names the *list*, not the library — this only unqueues the book.
            // Its shelf, its sessions and its rating all stay exactly as they
            // are; "Remove from Library" is the one that takes things away.
            case .removeFromWantToRead: #"Remove from "Want to read""#
            }
        }
    }

    private func perform(_ option: Option, book: Book) {
        switch option {
        case .startReading, .readAgain:
            store.startReading(book)

        case .finished:
            if let active = activeSession { finishing = active }

        case .didNotFinish:
            // Opens the sheet and writes nothing — same contract as
            // "Already read". Cancelling there leaves the book as it was.
            if let active = activeSession { abandoning = active }

        case .wantToRead:
            store.setWantToRead(book, true)

        case .removeFromWantToRead:
            // Just the flag. The book's shelf comes from its sessions, which
            // this doesn't touch, so it drops off the list and stays put
            // everywhere else.
            store.setWantToRead(book, false)

        case .moveBackToWantToRead:
            // No sheet: there's nothing to ask about, unlike finishing or
            // abandoning. The session is thrown away rather than recorded.
            store.moveBackToWantToRead(book)

        case .alreadyRead:
            // Nothing is written yet: the sheet's Save is what logs it, so
            // closing the sheet leaves the book exactly as it was.
            finishing = store.alreadyReadSession(for: book)
        }
    }
}
