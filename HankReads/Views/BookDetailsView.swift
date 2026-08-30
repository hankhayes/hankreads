import SwiftUI

/// Everything about one book, and every action you can take on it.
///
/// Takes a **book id, not a `Book`** — the store is the source of truth and the
/// book changes underneath this view (rating a session, editing the date). A
/// captured value would go stale the moment anything was edited.
struct BookDetailsView: View {
    let bookID: UUID

    @Environment(LibraryStore.self) private var store
    @Environment(ObsidianVault.self) private var vault
    @Environment(\.dismiss) private var dismiss

    @State private var editingSession: ReadingSession?
    @State private var editingBook = false
    @State private var confirmingDelete = false
    @State private var note: ObsidianVault.Note?

    private var book: Book? { store.snapshot.book(id: bookID) }
    private var activeSession: ReadingSession? { store.snapshot.activeSession(for: bookID) }
    private var sessions: [ReadingSession] { store.snapshot.sessions(for: bookID) }

    var body: some View {
        Group {
            if let book {
                content(for: book)
            } else {
                // The book was deleted (possibly by a sync from elsewhere).
                ContentUnavailableView("Book not found", systemImage: "book.closed")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if book != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            editingBook = true
                        } label: {
                            Label("Edit details", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            Label("Remove from Library", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(item: $editingSession) { SessionEditorSheet(session: $0) }
        .sheet(isPresented: $editingBook) {
            if let book { BookEditorSheet(book: book) }
        }
        // An `alert`, not a `confirmationDialog`: centred on screen rather than
        // slid up from the bottom edge, matching the edition picker's
        // duplicate warning. Losing a rating and a review deserves to land in
        // front of you, not at the far end of the screen from the menu that
        // raised it.
        //
        // An alert supplies no Cancel of its own, unlike a confirmation dialog
        // — see SessionSheets for the same trap.
        .alert("Remove from Library?", isPresented: $confirmingDelete) {
            Button("Cancel", role: .cancel) { }
            Button("Remove", role: .destructive) {
                if let book {
                    // Cascades: `deleteBook` drops the book *and* every session
                    // on it, so the ratings and reviews warned about here go
                    // with it, locally and on the server. The Obsidian note is
                    // never touched — that vault is read-only, always.
                    store.delete(book)
                    dismiss()
                }
            }
        } message: {
            Text("Any recorded readings and ratings for this book will be lost.")
        }
    }

    private func content(for book: Book) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroSection(book)
                metadata(book)

                if let blurb = book.blurb, !blurb.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("About").font(.headline)
                        ExpandableText(text: blurb, lineLimit: 6)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                notesSection(for: book)
                historySection
            }
            .padding()
        }
        // Keyed on the title, which *is* the lookup key, and on the vault, so
        // connecting one in Settings fills this in without a relaunch.
        .task(id: [vault.folderName ?? "", book.title]) {
            note = await vault.note(titled: book.title)
        }
    }

    // MARK: - Notes

    /// The matching note from the Obsidian vault, if there is one.
    ///
    /// **Silent when there's no match** — most books won't have a note, and an
    /// empty "Notes" heading on every one of them is pure noise. A vault that
    /// isn't configured yet behaves identically, since `note` stays nil.
    @ViewBuilder
    private func notesSection(for book: Book) -> some View {
        if let note, !note.text.trimmed.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                // Baseline-aligned so the two sit on one line despite the size
                // difference — centre alignment would leave the smaller text
                // floating.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Notes").font(.headline)
                    Spacer(minLength: 8)
                    if let folder = vault.folderName {
                        Text("vault: \(folder)")
                            .font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            // Truncate the head, not the tail: the folder name
                            // is the part worth reading, and it's at the end.
                            .truncationMode(.head)
                    }
                }

                NavigationLink {
                    BookNoteView(note: note)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "note.text")
                            .foregroundStyle(.secondary)
                        Text(notePreview(note.text))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(12)
                    // See HomeView: the grouped colour is invisible here.
                    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// First line of real prose for the preview row.
    ///
    /// Runs the note through the same parser as the reader rather than
    /// eyeballing lines, so YAML front matter and a leading heading — usually
    /// just the title again — are skipped for free.
    private func notePreview(_ note: String) -> String {
        for block in MarkdownBlock.parse(note) {
            switch block {
            case let .paragraph(text):
                return MarkdownBlock.resolvingWikiLinks(text)
            case let .list(items, _) where !items.isEmpty:
                return MarkdownBlock.resolvingWikiLinks(items[0].text)
            case let .quote(text):
                return MarkdownBlock.resolvingWikiLinks(text)
            default:
                continue
            }
        }
        return "Open note"
    }

    private static let heroCoverWidth: CGFloat = 128

    private func heroSection(_ book: Book) -> some View {
        HStack(alignment: .top, spacing: 18) {
            BookCover(book: book, width: Self.heroCoverWidth)

            VStack(alignment: .leading, spacing: 6) {
                // Nested so the title/author gap is independent of the spacing
                // below — one stack spacing would move both together.
                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title)
                        // `.title2` is 22pt at default sizing; this is that
                        // minus 4.
                        .font(.system(size: 18, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(book.authorLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                // Pushes the status and actions down so they sit on the cover's
                // bottom edge, however tall the title runs.
                Spacer(minLength: 10)

                statusBlock(for: book)

                BookActionButton(bookID: bookID)
            }
            // `minHeight`, not `height`: match the cover, but let the column
            // grow past it rather than clipping a long title.
            .frame(
                minHeight: BookCover.height(forWidth: Self.heroCoverWidth),
                alignment: .topLeading
            )

            Spacer(minLength: 0)
        }
    }

    /// Where the book stands, in the two lines above the action button.
    ///
    /// Keyed on the **shelf**, like `BookActionButton`'s menu, so a to-read book
    /// says so rather than showing nothing — which is what it did when this only
    /// ever summarised a session. A book with no sessions had no status line at
    /// all, leaving a gap where every other shelf has one.
    ///
    /// The `.wantToRead` branch is therefore the **never-opened** case only.
    /// A finished or abandoned book put *back* on the to-read list keeps its own
    /// shelf (see `shelf(for:)`), so it falls through and reports its last
    /// session — what you thought of it last time is the more useful fact when
    /// you're deciding whether to start it again.
    @ViewBuilder
    private func statusBlock(for book: Book) -> some View {
        if store.snapshot.shelf(for: book) == .wantToRead {
            VStack(alignment: .leading, spacing: 3) {
                Text("Want to read")
                    .font(.caption.weight(.medium))
                // "Added", matching `dateLine`'s "Started …" / "Finished …"
                // phrasing — the same shape of fact for a book that has no
                // reading dates yet.
                Text("Added \(book.dateAdded.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } else if let session = currentOrLatestSession {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.statusLine)
                    .font(.caption.weight(.medium))
                Text(session.dateLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if session.rating != nil {
                    // Read-only: rating is edited through the session.
                    // +2 on top of the stack's 3pt spacing — the stars
                    // otherwise crowd the date line.
                    StarRating(rating: .constant(session.rating), size: 11, spacing: 2)
                        .padding(.top, 2)
                }
            }
        }
    }

    /// The session in focus: the one in progress, else the most recent.
    /// `sessions` is newest-first, so `first` is the latest. Summarised beside
    /// the cover; the full run stays in History, which is also where a review
    /// or a did-not-finish reason is read.
    private var currentOrLatestSession: ReadingSession? {
        activeSession ?? sessions.first
    }

    // MARK: - Metadata

    private func metadata(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Details").font(.headline)
            VStack(spacing: 0) {
                MetadataRow(label: "Publisher", value: book.publisher)
                MetadataRow(label: "Published", value: book.publishedDate)
                MetadataRow(label: "Pages", value: book.pageCount.map(String.init))
                MetadataRow(label: "ISBN", value: book.isbn)
                MetadataRow(
                    label: "Added",
                    value: book.dateAdded.formatted(date: .abbreviated, time: .omitted)
                )
            }
        }
    }

    // MARK: - History

    /// Past and current sessions. **Absent entirely for a book you've never
    /// opened** — a heading over "No sessions yet" is just noise on a book
    /// that's only sitting on the to-read shelf.
    @ViewBuilder
    private var historySection: some View {
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("History").font(.headline)

                VStack(spacing: 10) {
                    ForEach(sessions) { session in
                        SessionCard(session: session) {
                            editingSession = session
                        } onDelete: {
                            store.delete(session)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Small pieces

private struct MetadataRow: View {
    let label: String
    let value: String?

    var body: some View {
        if let value, !value.isEmpty {
            HStack(alignment: .top) {
                Text(label)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 16)
                Text(value)
                    .multilineTextAlignment(.trailing)
            }
            .font(.callout)
            .padding(.vertical, 7)
            Divider()
        }
    }
}

struct ShelfBadge: View {
    let shelf: Shelf

    var body: some View {
        Text(shelf.title)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.15), in: .capsule)
            .foregroundStyle(tint)
    }

    private var tint: Color {
        switch shelf {
        case .currentlyReading: .blue
        case .wantToRead:       .orange
        case .finished:         .green
        case .didNotFinish:     .secondary
        }
    }
}

private struct SessionCard: View {
    let session: ReadingSession
    var onEdit: () -> Void
    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(session.statusLine)
                    .font(.subheadline.weight(.medium))
                Spacer()
                if session.rating != nil {
                    // Read-only: rating is edited by tapping into the session.
                    // Same 11pt as the hero, so ratings read consistently.
                    StarRating(rating: .constant(session.rating), size: 11, spacing: 2)
                }
            }

            Text(session.dateLine)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let review = session.review, !review.isEmpty {
                Text(review)
                    .font(.callout)
                    .padding(.top, 2)
            }

            if let reason = session.didNotFinishReason, !reason.isEmpty {
                Text(reason)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        // See HomeView: the grouped colour is invisible on a plain background.
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
        .contextMenu {
            Button { onEdit() } label: { Label("Edit", systemImage: "pencil") }
            Button(role: .destructive) { onDelete() } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .onTapGesture(perform: onEdit)
    }

}

/// Shared by the status card and the History rows, which show the same session
/// two ways — keeping the wording in one place stops them drifting apart.
extension ReadingSession {
    var statusLine: String {
        if isActive { return "Currently reading" }
        if didNotFinish { return "Did not finish" }
        return "Finished"
    }

    var dateLine: String {
        let formatted: (Date) -> String = { $0.formatted(date: .abbreviated, time: .omitted) }
        return switch (startDate, finishDate) {
        case let (start?, finish?): "\(formatted(start)) – \(formatted(finish))"
        case let (start?, nil):     "Started \(formatted(start))"
        case let (nil, finish?):    "Finished \(formatted(finish))"
        case (nil, nil):            "No dates recorded"
        }
    }
}
