import SwiftUI

/// Pick which edition of a book you actually own, from a wall of every cover
/// Open Library has for the work.
///
/// This is the reason the app is built on Open Library at all — it's the only
/// public book API that groups editions under a work, so "show me all the
/// covers" is a single request instead of guesswork.
struct EditionPickerView: View {
    let work: OpenLibraryClient.WorkResult
    /// Hands back the id of the book to open — the one just added, or the one
    /// already on the shelf — so search can close and reset behind us.
    var onFinished: (UUID) -> Void

    @Environment(LibraryStore.self) private var store
    @State private var editions: [OpenLibraryClient.Edition] = []
    @State private var blurb: String?
    @State private var selection: OpenLibraryClient.Edition?
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var confirmingSecondEdition = false

    private let client = OpenLibraryClient()
    private let columns = [GridItem(.adaptive(minimum: 92), spacing: 16)]

    /// Set when the selected edition is already on the shelf — the case where
    /// adding would leave two copies of the same thing.
    private var owned: Book? {
        store.snapshot.ownedEdition(key: selection?.key, isbn: selection?.isbn)
    }

    /// Other editions of this work you already have. Only consulted when
    /// `owned` is nil, so it never counts the selected edition against itself.
    private var otherOwnedEditions: [Book] {
        store.snapshot.books(inWork: work.key)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if isLoading {
                    ProgressView("Finding editions…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else if let loadError {
                    // A failed edition lookup must not block adding the book —
                    // we can still save it from the search result alone.
                    VStack(spacing: 8) {
                        Text("Couldn't load editions")
                            .font(.subheadline.weight(.medium))
                        Text(loadError)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                } else {
                    grid
                }
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom) { addBar }
        .navigationTitle("Choose an Edition")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        // Cancelling just dismisses, which leaves you on the grid with your
        // selection intact — the way back to picking a different edition.
        .alert("Already in your library", isPresented: $confirmingSecondEdition) {
            Button("Cancel", role: .cancel) { }
            Button("Add Anyway") { add() }
        } message: {
            Text("You already have a different edition of \(work.title). Adding this one keeps both, tracked separately.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(work.title)
                .font(.title2.weight(.semibold))
            Text(work.authorLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !editions.isEmpty {
                Text("\(editions.count) editions")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
            ForEach(editions) { edition in
                Button {
                    selection = edition
                } label: {
                    EditionTile(
                        edition: edition,
                        isSelected: selection?.id == edition.id
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Pinned above the home indicator so adding never requires scrolling back.
    ///
    /// The button has two jobs, because the edition you tapped may be one you
    /// already own: adding a duplicate of the *same* edition is never what
    /// anyone means, so that case turns into a way to go read it instead.
    private var addBar: some View {
        VStack(spacing: 8) {
            caption

            Button {
                if let owned {
                    onFinished(owned.id)
                } else if !otherOwnedEditions.isEmpty {
                    // A second edition is allowed, just rarely intended —
                    // confirm rather than block.
                    confirmingSecondEdition = true
                } else {
                    add()
                }
            } label: {
                Text(owned == nil ? "Add to Library" : "View in Library")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isLoading)
        }
        .padding()
        .background(.bar)
    }

    @ViewBuilder
    private var caption: some View {
        if owned != nil {
            Label("This edition is already on your shelf", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let selection {
            Text(selection.subtitle.isEmpty ? "Selected edition" : selection.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }

        // Editions and blurb are independent — fetch them together rather than
        // making the user wait for one then the other.
        async let editionsTask = client.editions(workKey: work.key)
        async let blurbTask = client.blurb(workKey: work.key)

        do {
            editions = try await editionsTask
            // Default to the first entry, which sorts as the best-looking
            // English edition with a cover.
            selection = editions.first
        } catch {
            loadError = error.localizedDescription
        }

        // A missing blurb is normal (~10% of books) and never an error.
        blurb = try? await blurbTask
    }

    private func add() {
        let book = OpenLibraryClient.makeBook(
            work: work,
            edition: selection,
            blurb: blurb
        )
        store.add(book)
        onFinished(book.id)
    }
}

private struct EditionTile: View {
    let edition: OpenLibraryClient.Edition
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BookCover(
                coverID: edition.coverID,
                title: edition.title,
                authors: "",
                width: 92
            )
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white, Color.accentColor)
                        .padding(4)
                }
            }

            Text(edition.publisher ?? "Unknown publisher")
                .font(.caption2.weight(.medium))
                .lineLimit(1)
            Text(edition.publishYear.map(String.init) ?? "—")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(width: 92, alignment: .leading)
    }
}
