import SwiftUI

/// The landing screen: what you're reading right now, then the three shelves.
struct HomeView: View {
    /// Owned by `RootView` so adding a book can push straight to its details.
    @Binding var path: [UUID]

    @Environment(LibraryStore.self) private var store
    @State private var showingSettings = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 32) {
                    if store.snapshot.books.isEmpty {
                        EmptyLibraryView()
                    } else {
                        shelves
                    }
                }
                .padding(.bottom)
            }
            .navigationTitle("hankreads")
            // The standard large title: big and left-aligned at rest,
            // collapsing and re-centring into the bar as you scroll.
            //
            // The title has to come from `.navigationTitle`, not a
            // `ToolbarItem` — iOS 26 renders toolbar items as glass capsules,
            // which is what turned this into a clipped, tappable pill before.
            .toolbarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // Deliberately outside the empty/populated branch: on a
                    // fresh install there are no books *and* no server
                    // configured, so the gear has to stay reachable to enter
                    // one.
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .navigationDestination(for: UUID.self) { bookID in
                BookDetailsView(bookID: bookID)
            }
            // No `.refreshable`: nothing edits the library server-side, so a
            // pull-to-refresh could only ever return what's already on screen.
            // Sync still runs on launch, after every local write, and from
            // Settings' "Sync now" — which is what actually drains the outbox.
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
        }
    }

    @ViewBuilder
    private var shelves: some View {
        let reading = store.snapshot.currentlyReading
        if !reading.isEmpty {
            // No section header: the card carries an "In progress" chip, which
            // says the same thing without a heading over a single item.
            VStack(spacing: 12) {
                ForEach(reading) { book in
                    CurrentlyReadingCard(book: book)
                        // Makes the *whole* card open the book, including the
                        // padding and the space beside the action button, which
                        // the links inside the card can't reach.
                        //
                        // The tap lives out here rather than in the card because
                        // this view owns `path`. It can't be a `NavigationLink`
                        // wrapping the card: the action button inside would stop
                        // receiving its own taps.
                        //
                        // Nested controls still win — a tap resolves to the
                        // deepest view under it, so the cover, the title, the
                        // "I'm finished" button and its menu all take their own
                        // taps and this never fires for them.
                        .contentShape(.rect(cornerRadius: 16))
                        .onTapGesture { path.append(book.id) }
                }
            }
            .padding(.horizontal)
        }

        ForEach(Shelf.sections, id: \.self) { shelf in
            let books = store.snapshot.books(on: shelf)
            if !books.isEmpty {
                ShelfRow(shelf: shelf, books: books)
            }
        }
    }
}

/// The hero card. Bigger than a shelf tile, and carries the one action you're
/// most likely to want: finishing the book.
private struct CurrentlyReadingCard: View {
    @Environment(LibraryStore.self) private var store
    let book: Book

    private static let coverWidth: CGFloat = 96

    private var session: ReadingSession? {
        store.snapshot.activeSession(for: book.id)
    }

    var body: some View {
        // Mirrors the BookDetails hero: cover on the left, text pinned to the
        // top, actions pushed down to the cover's bottom edge.
        //
        // The cover and the text are **two separate links** rather than one
        // wrapping the whole row. A Button placed inside a NavigationLink's
        // label never receives its own taps — the link takes them — so the
        // action button has to sit outside any link, which means the link can't
        // enclose the column it lives in.
        //
        // They stay even though HomeView makes the whole card tappable: the
        // links are what VoiceOver reads as buttons, and a bare tap gesture
        // carries no such trait. Combining the card into one element instead
        // would swallow the action button along with it.
        HStack(alignment: .top, spacing: 16) {
            NavigationLink(value: book.id) {
                BookCover(book: book, width: Self.coverWidth)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                NavigationLink(value: book.id) {
                    VStack(alignment: .leading, spacing: 8) {
                        statusRow

                        // Nested so the title/author gap stays independent of
                        // the gap under the chip — one stack spacing would move
                        // both together.
                        VStack(alignment: .leading, spacing: 4) {
                            Text(book.title)
                                // `.title3` is 20pt at default sizing; this is
                                // that minus 4.
                                .font(.system(size: 16, weight: .semibold))
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                            Text(book.authorLineSurnameFirst)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                // One line, so a long name truncates rather
                                // than wrapping — the surname leads, so what
                                // gets cut is the given name.
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 8)

                BookActionButton(bookID: book.id)
            }
            // `minHeight`, not `height`: match the cover, but let the column
            // grow past it rather than clipping a long title.
            .frame(
                minHeight: BookCover.height(forWidth: Self.coverWidth),
                alignment: .topLeading
            )
        }
        .padding(14)
        // `secondarySystemBackground`, not `secondarySystemGrouped`: this page
        // sits on the plain system background, where the grouped colour is also
        // white and the card disappears entirely.
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
    }

    /// Replaces the old section header — the chip states the shelf, and how
    /// long it's been sits beside it rather than under the author.
    private var statusRow: some View {
        HStack(spacing: 8) {
            Text("In progress")
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.blue.opacity(0.15), in: .capsule)
                .foregroundStyle(.blue)

            Spacer(minLength: 8)

            if let elapsed {
                // An `HStack` rather than a `Label`, which offers no way to
                // tighten the gap between its icon and title.
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                    Text(elapsed)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// "3 days", "1 week", "2 months" — the single largest unit, without the
    /// "ago" that `.relative` always appends.
    ///
    /// The unit is chosen here rather than handed to the formatter because
    /// `ComponentsFormatStyle` has no maximum-field count: passing several
    /// fields prints *all* the non-zero ones ("2 months, 3 days").
    private var elapsed: String? {
        guard let started = session?.startDate, started < .now else { return nil }

        let days = Calendar.current.dateComponents([.day], from: started, to: .now).day ?? 0
        // A day-granularity format would render a book started this morning as
        // "0 days".
        guard days >= 1 else { return "Today" }

        let field: Date.ComponentsFormatStyle.Field =
            if days >= 365 { .year }
            else if days >= 30 { .month }
            else if days >= 7 { .week }
            else { .day }

        return (started..<Date.now).formatted(.components(style: .wide, fields: [field]))
    }
}

/// One horizontally scrolling shelf.
private struct ShelfRow: View {
    let shelf: Shelf
    let books: [Book]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: shelf.title, count: books.count)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(books) { book in
                        NavigationLink(value: book.id) {
                            ShelfTile(book: book)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
            // Let covers' shadows breathe instead of being clipped by the
            // scroll view's bounds.
            .scrollClipDisabled()
        }
    }
}

private struct ShelfTile: View {
    let book: Book

    private static let coverWidth: CGFloat = 92

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BookCover(book: book, width: Self.coverWidth)

            // Nested so the title/author gap is independent of the gap under
            // the cover — a single stack spacing would move both together.
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(book.authorLineSurnameFirst)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: Self.coverWidth, alignment: .leading)
    }
}

struct SectionHeader: View {
    let title: String
    var count: Int?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.title3.weight(.semibold))
            if let count {
                Text("\(count)")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            Spacer()
        }
        .padding(.horizontal)
    }
}

private struct EmptyLibraryView: View {
    var body: some View {
        ContentUnavailableView {
            Label("No books yet", systemImage: "books.vertical")
        } description: {
            Text("Tap the search button to find a book and add it to your shelf.")
        }
        // It now lives inside the scroll view, which offers unbounded height —
        // without a floor it collapses to its intrinsic size and sits jammed
        // under the header instead of centred.
        .frame(maxWidth: .infinity, minHeight: 420)
    }
}
