import SwiftUI

/// The landing screen: what you're reading right now, then the three shelves.
struct HomeView: View {
    @Environment(LibraryStore.self) private var store
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            Group {
                if store.snapshot.books.isEmpty {
                    EmptyLibraryView()
                } else {
                    shelves
                }
            }
            .navigationTitle("HankReads")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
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
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .refreshable { await store.sync() }
        }
    }

    private var shelves: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                let reading = store.snapshot.currentlyReading
                if !reading.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: Shelf.currentlyReading.title, count: reading.count)
                        VStack(spacing: 12) {
                            ForEach(reading) { book in
                                CurrentlyReadingCard(book: book)
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                ForEach(Shelf.sections, id: \.self) { shelf in
                    let books = store.snapshot.books(on: shelf)
                    if !books.isEmpty {
                        ShelfRow(shelf: shelf, books: books)
                    }
                }
            }
            .padding(.vertical)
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
        HStack(alignment: .top, spacing: 16) {
            NavigationLink(value: book.id) {
                BookCover(book: book, width: Self.coverWidth)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                NavigationLink(value: book.id) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title)
                            // `.title3` is 20pt at default sizing; this is
                            // that minus 4.
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                        Text(book.authorLine)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)

                        if let started = session?.startDate {
                            Text("Started \(started.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 2)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BookCover(book: book, width: 104)

            // Nested so the title/author gap is independent of the gap under
            // the cover — a single stack spacing would move both together.
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(book.authorLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: 104, alignment: .leading)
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
            Text("Tap the + tab to search for a book and add it to your shelf.")
        }
    }
}
