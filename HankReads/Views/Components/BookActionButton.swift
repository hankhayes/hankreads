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
            if shelf == .currentlyReading { return [.didNotFinish] }
            // Already queued, so "Want to read" would be a button that does
            // nothing. What's left to say is that you've read it — which the
            // primary action, which starts a *new* session, doesn't cover.
            if onToReadList { return [.alreadyRead] }
            return [.wantToRead]
        }
    }

    private enum Option: Hashable {
        case startReading, finished, readAgain
        case wantToRead, alreadyRead, didNotFinish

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
            case .wantToRead:    #"Mark as "Want to Read""#
            case .alreadyRead:   "Already read"
            // Names the shelf it lands on, rather than describing the act of
            // putting it down — "Stop reading" read as a pause, which is not
            // what this records.
            case .didNotFinish:  #"Mark as "Did not finish""#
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

        case .alreadyRead:
            // Nothing is written yet: the sheet's Save is what logs it, so
            // closing the sheet leaves the book exactly as it was.
            finishing = store.alreadyReadSession(for: book)
        }
    }
}
