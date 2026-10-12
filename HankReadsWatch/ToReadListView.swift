import SwiftUI

/// Rows of title and author, nothing else — no covers, no taps.
struct ToReadListView: View {
    let list: WatchList?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(Shelf.wantToRead.title)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let list, !list.rows.isEmpty {
            List {
                // By position: the list is redrawn whole on every update and
                // two editions of one book can share a title and author, so
                // the row's content isn't an identity.
                ForEach(Array(list.rows.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                            .font(.headline)
                        Text(row.author)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        } else if list != nil {
            ContentUnavailableView(
                "Nothing to get",
                systemImage: "books.vertical",
                description: Text("Every book you want to read, you own.")
            )
        } else {
            // Never heard from the phone: a fresh install, or a watch app
            // installed before the phone app has run since.
            ContentUnavailableView(
                "No books yet",
                systemImage: "iphone",
                description: Text("Open HankReads on your iPhone.")
            )
        }
    }
}
