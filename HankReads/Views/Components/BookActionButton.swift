import SwiftUI

/// The look the action row's controls share.
///
/// **Its own type because `BookActionButton` is generic**, and a generic type
/// can hold no static stored properties — but the real reason it's worth having
/// is that anything passed as `trailing` has to wear the same glass and the
/// same circle, or it reads as a control borrowed from another screen.
enum BookActionStyle {
    /// Plain glass, worn by the button, its chevron and anything beside them,
    /// so the row reads as one control.
    static let glass: Glass = .regular

    /// Matches the height of a `.controlSize(.regular)` glass button, so the
    /// round controls sit level with the button rather than floating.
    static let side: CGFloat = 34
}

/// The split button that drives a book's reading state: a primary action plus a
/// chevron opening the alternates.
///
/// Its three states come straight from the spec and are derived **purely from
/// session history** — see `BookAction`, which the long-press menu shares.
///
/// Owns the finish/abandon sheets itself, so anywhere it's dropped in gets the
/// full flow without wiring state through the host view. It reads the book back
/// out of the store on every render rather than trusting the passed-in copy,
/// which would go stale the moment an action changed it.
struct BookActionButton<Trailing: View>: View {
    let bookID: UUID

    /// Extra controls riding in the same row, **to the right of the chevron** —
    /// `BookDetailsView`'s owned toggle, and nothing else so far. Empty
    /// everywhere else, so Home's card keeps just the button and its chevron.
    ///
    /// Taken as content rather than a flag because the row is the only thing
    /// this view knows about: what sits in it is the host's business, and the
    /// alternative was teaching a reading-state control what "owned" means.
    private let trailing: Trailing

    init(bookID: UUID, @ViewBuilder trailing: () -> Trailing) {
        self.bookID = bookID
        self.trailing = trailing()
    }

    @Environment(LibraryStore.self) private var store

    @State private var finishing: ReadingSession?
    @State private var abandoning: ReadingSession?

    private var book: Book? { store.snapshot.book(id: bookID) }

    var body: some View {
        if let book {
            let action = BookAction(bookID: bookID, in: store.snapshot)

            HStack(spacing: 6) {
                Button {
                    perform(action.primary)
                } label: {
                    Text(action.primary.label)
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass(BookActionStyle.glass))

                // `Menu` is styled by `MenuStyle`, **not** `ButtonStyle` — a
                // `.buttonStyle(.glass(…))` here is silently ignored, which is
                // why the chevron stayed unstyled while the button beside it
                // didn't. Applying the material straight to the label works.
                Menu {
                    ForEach(action.alternates, id: \.self) { option in
                        Button(option.label) { perform(option) }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        // Square frame sized to a regular glass button's
                        // height, so the pair lines up.
                        .frame(width: BookActionStyle.side, height: BookActionStyle.side)
                        .glassEffect(BookActionStyle.glass, in: .circle)
                }
                // A menu colours its label with the tint, which overrides the
                // `foregroundStyle` above and leaves the chevron accent-blue.
                // `.primary` is the black/white label colour, so it also stays
                // legible in dark mode.
                .tint(.primary)

                trailing

                // Sized to their content and left-aligned rather than stretched
                // across the width.
                Spacer(minLength: 0)
            }
            .controlSize(.regular)
            .sheet(item: $finishing) { FinishSessionSheet(session: $0) }
            .sheet(item: $abandoning) { AbandonSessionSheet(session: $0) }
        }
    }

    private func perform(_ option: BookActionOption) {
        switch store.perform(option, on: bookID) {
        case .finish(let session):  finishing = session
        case .abandon(let session): abandoning = session
        case .done, .unavailable:   break
        }
    }
}

/// The plain `BookActionButton(bookID:)` — a button and its chevron, nothing
/// riding along. What Home's card and every other host uses.
extension BookActionButton where Trailing == EmptyView {
    init(bookID: UUID) {
        self.init(bookID: bookID) { EmptyView() }
    }
}
