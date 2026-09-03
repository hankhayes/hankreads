import SwiftUI

/// Placeholder, per the spec — "we'll work on this later."
///
/// It's a plain sorted list of everything rather than an empty screen, so the
/// tab is useful in the meantime and there's something real to iterate on when
/// we design it properly.
struct LibraryView: View {
    /// Owned by `RootView` so adding a book can push straight to its details.
    @Binding var path: [UUID]

    @Environment(LibraryStore.self) private var store

    /// The lit chip, if any. **Nil means everything** — see
    /// `books(shelf:matching:)`, which is where the filtering lives so it can
    /// be exercised without a simulator.
    ///
    /// Bound from `RootView` rather than owned here, along with the search
    /// text, because Home's "See N more" arrives by lighting a chip from
    /// outside — and has to clear the search field on the way in, or a query
    /// left over from a previous visit filters the shelf you just asked for.
    @Binding var selectedShelf: Shelf?
    @Binding var searchText: String

    private var books: [Book] {
        store.snapshot.books(shelf: selectedShelf, matching: searchText)
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if store.snapshot.books.isEmpty {
                    ContentUnavailableView(
                        "Nothing here yet",
                        systemImage: "books.vertical",
                        description: Text("Books you add will show up here.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 380)
                    .listRowSeparator(.hidden)
                } else {
                    // An ordinary first row, not a section header: headers pin
                    // in a `.plain` list, and these are meant to scroll away
                    // with the large title.
                    filterBar
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)

                    if books.isEmpty {
                        emptyResult
                            .frame(maxWidth: .infinity, minHeight: 280)
                            .listRowSeparator(.hidden)
                    } else {
                        ForEach(books) { book in
                            NavigationLink(value: book.id) {
                                LibraryRow(book: book, shelf: store.snapshot.shelf(for: book))
                            }
                            .bookContextMenu(bookID: book.id)
                        }
                    }
                }
            }
            .listStyle(.plain)
            // **The chips row is short because of this.** A plain list row has
            // a ~44pt floor whatever it contains, which the chips sit well
            // under — trimming their padding alone did nothing. Safe to set for
            // the whole list: a book row is as tall as its 44pt-wide cover, and
            // the empty states carry explicit `minHeight`s.
            .environment(\.defaultMinListRowHeight, 0)
            .navigationTitle("Library")
            // Matches Home: standard large title that collapses on scroll. See
            // HomeView for why it comes from `.navigationTitle` rather than a
            // `ToolbarItem`.
            .toolbarTitleDisplayMode(.large)
            // Back to the native field now that there's a navigation bar to put
            // it in — `.searchable` renders *into* that bar, which is why this
            // had to be a hand-built field while the bar was hidden.
            .searchable(text: $searchText, prompt: "Title or author")
            // No `.refreshable`, same as Home — see HomeView for why.
            .navigationDestination(for: UUID.self) { BookDetailsView(bookID: $0) }
        }
    }

    /// One chip per shelf, scrolling sideways. Sits at the top of the list and
    /// **scrolls away with the large title** — it isn't pinned.
    ///
    /// Each chip is a **`Toggle`**, so it stays a toggle to VoiceOver, wearing
    /// `ChipToggleStyle` — see there for why the stock `.button` style wasn't
    /// enough.
    ///
    /// ## Two APIs that look right and aren't
    ///
    /// **`.safeAreaBar(edge: .top)`** (iOS 26) was built first and breaks
    /// against a large navigation title, in two ways worth writing down so it
    /// doesn't get re-tried: its bar material paints **over the large title**,
    /// so the word "Library" reads as sitting behind glass; and the top
    /// safe-area inset *changes as the title collapses*, so the bar resizes
    /// mid-scroll, the scroll view chases it with a content-inset adjustment,
    /// and the list **stutters on the way back up and can't settle at the top**.
    ///
    /// **`.searchScopes`** is the wrong shape — a *segmented* picker, which
    /// doesn't scroll and would squeeze four titles this long into one phone
    /// width, and every `SearchScopeActivation` only shows it **while search is
    /// active**, where these need to be there all the time.
    ///
    /// A plain row in the list is neither: nothing touches the safe area, and
    /// the chips ride the content the way the title does.
    private var filterBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Shelf.allCases, id: \.self) { shelf in
                    Toggle(shelf.title, isOn: binding(for: shelf))
                        .toggleStyle(.chip)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    /// One at a time: lighting a chip unlights whichever was lit, and tapping
    /// the lit one clears it back to everything.
    ///
    /// **No "All" chip.** Unlighting the current one already means all, and a
    /// chip that clears its neighbours rather than joining them would behave
    /// unlike every other chip in the row.
    private func binding(for shelf: Shelf) -> Binding<Bool> {
        Binding(
            get: { selectedShelf == shelf },
            set: { isOn in
                withAnimation(.snappy(duration: 0.2)) {
                    selectedShelf = isOn ? shelf : nil
                }
            }
        )
    }

    /// Nothing matched. Which of the two reasons it is decides what to say, and
    /// more importantly what to offer — a filter you forgot is on looks
    /// identical to a search with no hits, and only one of them has a fix.
    @ViewBuilder
    private var emptyResult: some View {
        if !searchText.trimmed.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            ContentUnavailableView {
                Label("No books here", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("Nothing on \(selectedShelf?.title ?? "this shelf").")
            } actions: {
                Button("Show all books") {
                    withAnimation(.snappy(duration: 0.2)) { selectedShelf = nil }
                }
            }
        }
    }
}

/// Black on grey, inverting to white on black when lit.
///
/// **This started as the stock `.toggleStyle(.button)` and had to stop.** That
/// style picks its own fill and label colours from the tint, and the ask here is
/// a specific pair the system doesn't offer: a neutral grey chip that turns
/// solid. The `Toggle` itself is kept rather than dropping to a `Button`, so
/// the row still reports as a toggle with an on/off state to VoiceOver.
///
/// The colours are **semantic, not literal black and white** — `.primary`
/// against `.systemBackground` — so the pair inverts in dark mode instead of
/// painting a black chip onto a black screen.
private struct ChipToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { configuration.isOn.toggle() }
        } label: {
            configuration.label
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(configuration.isOn ? Color(.systemBackground) : .primary)
                .background(
                    configuration.isOn ? Color.primary : Color(.secondarySystemFill),
                    in: .capsule
                )
        }
        // `.plain`, or the enclosing style paints a second background behind
        // the capsule.
        .buttonStyle(.plain)
    }
}

extension ToggleStyle where Self == ChipToggleStyle {
    fileprivate static var chip: ChipToggleStyle { .init() }
}

private struct LibraryRow: View {
    let book: Book
    let shelf: Shelf

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            BookCover(book: book, width: 44)

            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Text(book.authorLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                ShelfBadge(shelf: shelf)
            }
        }
        .padding(.vertical, 4)
    }
}
