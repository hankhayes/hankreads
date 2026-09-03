import SwiftUI

extension View {
    /// A long-press menu holding everything the split button offers: its primary
    /// action, then a rule, then the alternates from its chevron.
    ///
    /// **Not used on the Currently Reading card**, whose action button is right
    /// there beside the cover.
    func bookContextMenu(bookID: UUID) -> some View {
        modifier(BookContextMenu(bookID: bookID))
    }
}

/// The long press, and the two sheets a couple of its options need.
///
/// **The sheets hang off the view the menu is attached to, not off the menu.**
/// A `.sheet` inside `contextMenu` content never presents — that content is
/// rendered in the system's own preview context and torn down as the menu
/// closes — so the state lives here and the presentation stays on the row.
private struct BookContextMenu: ViewModifier {
    let bookID: UUID

    @Environment(LibraryStore.self) private var store

    @State private var finishing: ReadingSession?
    @State private var abandoning: ReadingSession?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                // Read at menu-open time, not captured: a book's options change
                // as you act on it, and a menu built from a stale shelf would
                // offer to start a book that's already open.
                let action = BookAction(bookID: bookID, in: store.snapshot)

                // **Two `Section`s, which is what draws the rule between them.**
                // A menu separates its sections itself; a `Divider()` here would
                // be second-guessing that.
                Section { item(action.primary) }
                Section {
                    ForEach(action.alternates, id: \.self) { item($0) }
                }
            }
            .sheet(item: $finishing) { FinishSessionSheet(session: $0) }
            .sheet(item: $abandoning) { AbandonSessionSheet(session: $0) }
    }

    private func item(_ option: BookActionOption) -> some View {
        Button {
            perform(option)
        } label: {
            Label(option.label, systemImage: option.symbol)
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
