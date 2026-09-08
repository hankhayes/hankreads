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
    /// Filled in by `RootView`; see the `showAuthor` environment value there.
    @Environment(\.showAuthor) private var showAuthor

    @State private var editingSession: ReadingSession?
    @State private var editingBook = false
    @State private var changingCover = false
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
                        // Hidden rather than disabled when there's no work key:
                        // a book added through the picker's load-error path, or
                        // restored from an old backup, has no work to list
                        // editions of, and a permanently greyed row is just a
                        // question with no answer.
                        if book?.workKey != nil {
                            Button {
                                changingCover = true
                            } label: {
                                Label("Change cover", systemImage: "photo")
                            }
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
        // The picker brings its own title and Cancel button but not a stack —
        // in the add flow it's pushed onto search's. Presented here, it needs
        // one of its own.
        .sheet(isPresented: $changingCover) {
            if let book {
                NavigationStack {
                    EditionPickerView(purpose: .change(book)) { _ in
                        changingCover = false
                    }
                }
            }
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
                    authorLine(book)
                }

                // Pushes the status and actions down so they sit on the cover's
                // bottom edge, however tall the title runs.
                Spacer(minLength: 10)

                statusBlock(for: book)

                BookActionButton(bookID: bookID) {
                    OwnedToggle(book: book)
                }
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

    /// The authors, each name its own tap target: Library, searching for that
    /// name. See `AuthorLink` for why this is one `Text` with links in it and
    /// not a button per author.
    ///
    /// **The `openURL` override is scoped to this `Text` on purpose.** Put on
    /// the whole screen it would also intercept `BookNoteView`'s
    /// `shareddocuments://` link out to Files, which would then depend on
    /// `.systemAction` falling through correctly — a working feature made
    /// conditional on a subtlety, for no gain. Nothing but an author link can
    /// reach this handler, so `.discarded` is the honest answer for anything
    /// else rather than a fall-through that never happens.
    ///
    /// `.secondary` still colours the commas and the "Unknown author" case; the
    /// linked runs take the accent colour from SwiftUI, which is the affordance
    /// — a name that reads as tappable, the way a developer's name does in the
    /// App Store.
    private func authorLine(_ book: Book) -> some View {
        Text(AuthorLink.line(for: book.authors))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .environment(\.openURL, OpenURLAction { url in
                guard let name = AuthorLink.name(from: url) else { return .discarded }
                showAuthor(name)
                return .handled
            })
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
        // Neither can reach a badge — `shelf(for:)` only ever returns the four
        // derived shelves — but the badge takes a `Shelf`, so they need an
        // answer rather than a `default` that would swallow the next real one.
        case .owned:            .brown
        case .unowned:          .secondary
        }
    }
}

/// A `Label` with a chosen gap between glyph and text.
///
/// SwiftUI has no spacing knob for this — the four built-in styles choose which
/// *parts* to show, not how far apart — so the only way to close the default gap
/// is to lay the configuration out yourself. Worth a type rather than an ad-hoc
/// `HStack` of `Image` and `Text`: a Label is a single accessibility element
/// reading "13 days", where the loose pair is two.
private struct TightLabel: LabelStyle {
    let spacing: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: spacing) {
            configuration.icon
            configuration.title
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

            // The clock rides on the date line rather than up beside the status
            // title: both are facts about *when*, and the title line already
            // carries the rating on its right.
            //
            // Pushed to the trailing edge, where it sits under the stars above
            // — the card then has one right-hand column of at-a-glance figures
            // rather than two ragged ones.
            HStack(spacing: 0) {
                Text(session.dateLine)
                if let duration = session.durationLine {
                    // Never lets a long date line run into the clock.
                    Spacer(minLength: 12)
                    Label(duration, systemImage: "clock")
                        // The glyph is the separator — at caption size a full-
                        // size one outweighs the text it labels.
                        .imageScale(.small)
                        .labelStyle(TightLabel(spacing: 3))
                }
            }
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

    /// **One** date, not a range — the date that matters for the state the
    /// session is in. A finished read's start date is still in the editor, and
    /// on the card the span is better said by `durationLine` than by making you
    /// subtract two dates yourself.
    var dateLine: String {
        let formatted: (Date) -> String = { $0.formatted(date: .abbreviated, time: .omitted) }

        if isActive {
            // Reachable: the editor can clear a running session's start date.
            guard let startDate else { return "No start date recorded" }
            return "Started on \(formatted(startDate))"
        }

        if didNotFinish {
            // "Set aside", not "Stopped" or "Abandoned" — it's the gentlest of
            // the three, and the one that leaves the door open, which is the
            // point of keeping the book on the shelf at all.
            if let finishDate { return "Set aside on \(formatted(finishDate))" }
            // Abandoned before sessions carried an end date. The start is the
            // only thing we know about it.
            if let startDate { return "Started on \(formatted(startDate))" }
            return "No dates recorded"
        }

        guard let finishDate else { return "No finish date recorded" }
        return "Finished on \(formatted(finishDate))"
    }

    /// How long it took, or how long it's been — the figure beside the clock.
    /// Nil wherever `elapsedDays` is, which is where the card simply shows no
    /// clock rather than an empty one.
    var durationLine: String? {
        guard let elapsedDays else { return nil }
        // A book you picked up today has been going no time at all, which
        // "0 days" states awkwardly and this states plainly.
        if isActive && elapsedDays == 0 { return "Started today" }
        // Begun and finished inside one calendar day took a day to read, not
        // zero, so a completed span floors at one. The cost is that a same-day
        // read and an overnight one both report "1 day" — the right trade,
        // since the alternative is a figure that reads as no time passing.
        let days = max(elapsedDays, 1)
        return days == 1 ? "1 day" : "\(days) days"
    }
}

/// Own it or don't — a circular button beside the chevron, dressed exactly like
/// it (added 2026-09-07).
///
/// **Nothing but the icon says which way it is**, which is the whole ask: a
/// `books.vertical.fill` for owned, an empty `circle` for not. No label, no
/// count, no confirmation — the state you're looking at is the state it's in,
/// and one tap changes it. VoiceOver gets what the icon says silently.
///
/// Takes the book rather than an id because it's already inside a view that has
/// one in hand, and reading it back out of the store would just be the same
/// value one lookup later.
private struct OwnedToggle: View {
    @Environment(LibraryStore.self) private var store
    let book: Book

    var body: some View {
        Button {
            store.setOwned(book, !book.owned)
        } label: {
            Image(systemName: book.owned ? "books.vertical.fill" : "circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: BookActionStyle.side, height: BookActionStyle.side)
                .glassEffect(BookActionStyle.glass, in: .circle)
        }
        // Plain, so the glass circle is the whole button and nothing tints it.
        .buttonStyle(.plain)
        .accessibilityLabel(book.owned ? "Owned" : "Not owned")
        .accessibilityHint("Double tap to change whether you own this book")
    }
}
