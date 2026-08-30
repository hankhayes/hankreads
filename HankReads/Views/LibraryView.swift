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
    @State private var searchText = ""

    private var books: [Book] {
        let all = store.snapshot.books.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
        guard !searchText.trimmed.isEmpty else { return all }
        return all.filter {
            $0.title.localizedCaseInsensitiveContains(searchText)
                || $0.authorLine.localizedCaseInsensitiveContains(searchText)
        }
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
                } else if books.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                        .frame(maxWidth: .infinity, minHeight: 280)
                        .listRowSeparator(.hidden)
                } else {
                    ForEach(books) { book in
                        NavigationLink(value: book.id) {
                            LibraryRow(book: book, shelf: store.snapshot.shelf(for: book))
                        }
                    }
                }
            }
            .listStyle(.plain)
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
