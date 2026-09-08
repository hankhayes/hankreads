import SwiftUI

/// The landing screen: the shelves the owner chose, in the order they chose.
struct HomeView: View {
    /// Owned by `RootView` so adding a book can push straight to its details.
    @Binding var path: [UUID]

    /// Hands a shelf to the Library tab — what "See N more" does. Lives in
    /// `RootView` because it changes tabs and lights Library's chip, neither of
    /// which Home can reach.
    let showEverything: (Shelf) -> Void

    @Environment(LibraryStore.self) private var store

    /// **One `.sheet(item:)` for both screens, not two `.sheet(isPresented:)`.**
    /// Sibling presentation modifiers in one hierarchy are the trap that made
    /// "Choose backup folder…" silently do nothing in Settings — only the outer
    /// one presents. Same shape as that fix.
    @State private var sheet: SheetTarget?

    private enum SheetTarget: String, Identifiable {
        case settings, editHome
        var id: String { rawValue }
    }

    /// Which shelves to draw and in what order. The same key `EditHomeView`
    /// writes, so closing that sheet reveals a Home already rearranged.
    @AppStorage(HomeLayout.storageKey) private var layout: HomeLayout = .default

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
                ToolbarItem(placement: .topBarLeading) {
                    // Absent on an empty library, unlike the gear: with no
                    // books, every shelf is empty and rearranging them changes
                    // nothing you can see. Same rule as the dropdown menus —
                    // never offer a control that does nothing.
                    if !store.snapshot.books.isEmpty {
                        Button("Edit") { sheet = .editHome }
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    // Deliberately outside the empty/populated branch: the
                    // backup folder is worth setting up before there's anything
                    // to back up, so the gear has to stay reachable.
                    Button {
                        sheet = .settings
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .navigationDestination(for: UUID.self) { bookID in
                BookDetailsView(bookID: bookID)
            }
            // No `.refreshable`: this device is the only thing that edits the
            // library, so a pull-to-refresh could only ever return what's
            // already on screen.
            .sheet(item: $sheet) { target in
                switch target {
                case .settings: SettingsView()
                case .editHome: EditHomeView()
                }
            }
        }
    }

    /// The sections to draw: the owner's order, minus what they've hidden,
    /// minus whatever has no books in it.
    ///
    /// **Emptiness still wins over visibility.** Ticking a shelf says "show this
    /// when there's something in it", not "reserve a heading" — which is what
    /// Home always did, and is why the edit screen prints each shelf's count.
    private var sections: [Shelf] {
        layout.visibleOrder.filter { !store.snapshot.books(on: $0).isEmpty }
    }

    @ViewBuilder
    private var shelves: some View {
        if sections.isEmpty {
            // Only reachable by hiding everything — with books on the shelves,
            // at least one section always has something in it.
            NothingOnHomeView { sheet = .editHome }
        } else {
            ForEach(sections, id: \.self) { shelf in
                if shelf == .currentlyReading {
                    currentlyReading
                } else {
                    ShelfRow(shelf: shelf, content: store.snapshot.homeShelf(shelf)) {
                        showEverything(shelf)
                    }
                }
            }
        }
    }

    /// The hero card(s), which is what Currently Reading renders as instead of
    /// a `ShelfRow` — the one shelf with its own presentation. It can still be
    /// moved and hidden like any other.
    ///
    /// Sorted by `snapshot.currentlyReading` (most recently started first)
    /// rather than `books(on:)` (most recently added), which is the more useful
    /// order for the one section you're actually in the middle of.
    @ViewBuilder
    private var currentlyReading: some View {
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

/// One horizontally scrolling shelf, **capped at `Shelf.homeLimit` tiles**.
///
/// Past that the row ends in a button into Library rather than growing: a shelf
/// of forty is faster to search than to scroll, and Library is already the
/// screen with the search field and the chips.
///
/// The header still counts the *whole* shelf — see `HomeShelf`, which carries
/// the total alongside the trimmed list precisely so the number by the title
/// doesn't quietly become "10".
private struct ShelfRow: View {
    let shelf: Shelf
    let content: HomeShelf
    let showEverything: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The count is the row's second way into Library, and the only
            // one a shelf under `Shelf.homeLimit` has — there's no *See N more*
            // tile when everything already fits.
            SectionHeader(title: shelf.title, count: content.total, showEverything: showEverything)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(content.books) { book in
                        NavigationLink(value: book.id) {
                            ShelfTile(book: book)
                        }
                        .buttonStyle(.plain)
                        .bookContextMenu(bookID: book.id)
                    }

                    if content.overflow > 0 {
                        SeeMoreTile(
                            shelf: shelf,
                            count: content.overflow,
                            action: showEverything
                        )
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

    // Not `private`: `SeeMoreTile` sizes itself off this so the two match, and
    // a private member isn't visible to a sibling type even in the same file.
    static let coverWidth: CGFloat = 92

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

/// The tile that ends an over-full shelf. Sized to a cover so the row keeps its
/// rhythm, but deliberately *not* dressed as one — no artwork, no shadow — so
/// it doesn't read as a book you own.
private struct SeeMoreTile: View {
    let shelf: Shelf
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 17, weight: .semibold))
                Text("See \(count) more")
                    .font(.caption.weight(.medium))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .frame(
                width: ShelfTile.coverWidth,
                height: BookCover.height(forWidth: ShelfTile.coverWidth)
            )
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        // The visible label reads fine beside its row on screen; out of that
        // context — which is how VoiceOver meets it — it needs the shelf named.
        .accessibilityLabel("See \(count) more in \(shelf.title)")
    }
}

/// A section title with the size of the shelf beside it.
///
/// **The number is a shortcut into Library** when `showEverything` is given
/// (added 2026-09-07): tapping it opens this shelf whole, the same place *See N
/// more* goes. It stays dressed as a count — no accent colour, no chevron —
/// because being legible as a number is its first job, and every shelf is
/// reachable without it. Nothing is lost by never finding it.
struct SectionHeader: View {
    let title: String
    var count: Int?

    /// Nil leaves the count as plain text, which is what a header with no shelf
    /// behind it wants.
    var showEverything: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.title3.weight(.semibold))
            if let count {
                countLabel(count)
            }
            Spacer()
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private func countLabel(_ count: Int) -> some View {
        let label = Text("\(count)")
            .font(.subheadline)
            .foregroundStyle(.tertiary)
            .monospacedDigit()

        if let showEverything {
            label
                // **Padded out and straight back in.** Two digits at subheadline
                // is a target around 16pt wide — half of what a finger needs —
                // and the negative padding hands the layout back the size it
                // had, so the number doesn't move and the baseline the HStack
                // aligns on stays where the title expects it. The 12pt of slop
                // to the left overlaps the title's frame by 4; the title takes
                // no taps, so nothing is stolen.
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .contentShape(.rect)
                .onTapGesture(perform: showEverything)
                .padding(.vertical, -10)
                .padding(.horizontal, -12)
                // A tap gesture carries no trait of its own — the same gap
                // `CurrentlyReadingCard` notes about its card — so without these
                // VoiceOver meets a number it can read and can't fire. Named
                // rather than left as "12", because out of context that's not a
                // destination.
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("See all \(count) in \(title)")
                .accessibilityAction(.default, showEverything)
        } else {
            label
        }
    }
}

/// Shown when there *are* books but every shelf holding them is hidden — the
/// one way to arrive at a blank Home. Without it the screen is simply empty,
/// with nothing saying why or how to undo it.
private struct NothingOnHomeView: View {
    let edit: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Nothing on Home", systemImage: "square.stack.3d.up.slash")
        } description: {
            Text("Every shelf is hidden. Your books are all still in the Library tab.")
        } actions: {
            Button("Choose shelves", action: edit)
        }
        .frame(maxWidth: .infinity, minHeight: 420)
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
