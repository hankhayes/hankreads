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

    @State private var finishing: ReadingSession?

    private var session: ReadingSession? {
        store.snapshot.activeSession(for: book.id)
    }

    var body: some View {
        // The link and the button are **siblings**, not nested: a Button placed
        // inside a NavigationLink's label never receives its own taps — the
        // link takes them — so "I'm finished" would just open the detail page.
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: book.id) {
                HStack(alignment: .top, spacing: 16) {
                    BookCover(book: book, width: 96)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(book.title)
                            .font(.title3.weight(.semibold))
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
            }
            .buttonStyle(.plain)

            if let session {
                Button {
                    finishing = session
                } label: {
                    Text("I'm finished")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
        }
        .padding(14)
        // `secondarySystemBackground`, not `secondarySystemGrouped`: this page
        // sits on the plain system background, where the grouped colour is also
        // white and the card disappears entirely.
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
        .sheet(item: $finishing) { session in
            FinishSessionSheet(session: session)
        }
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
            Text(book.title)
                .font(.caption.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(book.authorLine)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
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
