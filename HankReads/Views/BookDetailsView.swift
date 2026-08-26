import SwiftUI

/// Everything about one book, and every action you can take on it.
///
/// Takes a **book id, not a `Book`** — the store is the source of truth and the
/// book changes underneath this view (rating a session, editing the date). A
/// captured value would go stale the moment anything was edited.
struct BookDetailsView: View {
    let bookID: UUID

    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var finishing: ReadingSession?
    @State private var abandoning: ReadingSession?
    @State private var editingSession: ReadingSession?
    @State private var editingBook = false
    @State private var confirmingDelete = false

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
                            Label("Delete book", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(item: $finishing) { FinishSessionSheet(session: $0) }
        .sheet(item: $abandoning) { AbandonSessionSheet(session: $0) }
        .sheet(item: $editingSession) { SessionEditorSheet(session: $0) }
        .sheet(isPresented: $editingBook) {
            if let book { BookEditorSheet(book: book) }
        }
        .confirmationDialog(
            "Delete this book?",
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let book {
                    store.delete(book)
                    dismiss()
                }
            }
        } message: {
            Text("Its reading sessions will be deleted too. This can't be undone.")
        }
    }

    private func content(for book: Book) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroSection(book)
                actionButton(book)
                metadata(book)

                if let blurb = book.blurb, !blurb.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("About").font(.headline)
                        Text(blurb)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                historySection
            }
            .padding()
        }
    }

    private func heroSection(_ book: Book) -> some View {
        HStack(alignment: .top, spacing: 18) {
            BookCover(book: book, width: 128)

            VStack(alignment: .leading, spacing: 6) {
                Text(book.title)
                    .font(.title2.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(book.authorLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if let latest = sessions.first(where: { $0.rating != nil }),
                   let rating = latest.rating {
                    StarRating(rating: .constant(rating), size: 15)
                        .padding(.top, 4)
                }

                ShelfBadge(shelf: store.snapshot.shelf(for: book))
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - The action button

    /// A split button: the main action, plus a chevron opening the alternates.
    /// Its three states are driven purely by session history — see `Action`.
    @ViewBuilder
    private func actionButton(_ book: Book) -> some View {
        let action = Action(hasActive: activeSession != nil, hasHistory: !sessions.isEmpty)

        HStack(spacing: 6) {
            Button {
                perform(action.primary, book: book)
            } label: {
                Text(action.primary.label)
                    .font(.subheadline.weight(.semibold))
            }
            // Plain `.glass`, not `.glassProminent` — the prominent variant is
            // tinted, and the point was to get away from the solid blue.
            .buttonStyle(.glass)

            Menu {
                ForEach(action.alternates, id: \.self) { option in
                    Button(option.label) { perform(option, book: book) }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.glass)

            // Sized to their content and left-aligned rather than stretched
            // across the page.
            Spacer(minLength: 0)
        }
        .controlSize(.regular)
    }

    /// The three states from the spec, and what each offers.
    private struct Action {
        let hasActive: Bool
        let hasHistory: Bool

        var primary: Option {
            if hasActive { return .finished }
            return hasHistory ? .readAgain : .startReading
        }

        var alternates: [Option] {
            if hasActive { return [.stopReading] }
            if hasHistory { return [.wantToRead] }
            return [.wantToRead, .alreadyRead]
        }
    }

    private enum Option: Hashable {
        case startReading, finished, readAgain
        case wantToRead, alreadyRead, stopReading

        var label: String {
            switch self {
            case .startReading: "Start reading"
            case .finished:     "I'm finished"
            case .readAgain:    "Read again"
            case .wantToRead:   "Want to read"
            case .alreadyRead:  "Already read"
            case .stopReading:  "Stop reading"
            }
        }
    }

    private func perform(_ option: Option, book: Book) {
        switch option {
        case .startReading, .readAgain:
            store.startReading(book)

        case .finished:
            if let active = activeSession { finishing = active }

        case .stopReading:
            if let active = activeSession { abandoning = active }

        case .wantToRead:
            store.setWantToRead(book, true)

        case .alreadyRead:
            // Log the completed session, then immediately offer to rate it —
            // same prompt as finishing a book normally.
            finishing = store.markAlreadyRead(book)
        }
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
                Text(statusLine)
                    .font(.subheadline.weight(.medium))
                Spacer()
                if let rating = session.rating {
                    RatingBadge(rating: rating)
                }
            }

            Text(dateLine)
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

    private var statusLine: String {
        if session.isActive { return "Currently reading" }
        if session.didNotFinish { return "Did not finish" }
        return "Finished"
    }

    private var dateLine: String {
        let formatter: (Date) -> String = { $0.formatted(date: .abbreviated, time: .omitted) }
        return switch (session.startDate, session.finishDate) {
        case let (start?, finish?): "\(formatter(start)) – \(formatter(finish))"
        case let (start?, nil):     "Started \(formatter(start))"
        case let (nil, finish?):    "Finished \(formatter(finish))"
        case (nil, nil):            "No dates recorded"
        }
    }
}
