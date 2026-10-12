import Foundation
import Observation

/// The app's single source of truth.
///
/// Every mutation follows the same path: **apply in memory → save.** The UI
/// updates immediately and nothing waits on anything.
///
/// **This used to be the front half of a sync client** — apply locally, queue in
/// an outbox, push to `hankreadsd` on the mac mini, adopt whatever came back.
/// The server was retired on 2026-08-31 in favour of `LibraryBackup`, since a
/// folder of backup files covers the one thing the daemon was really for:
/// getting the library onto a new phone. What's left is what the app always did
/// first and showed from anyway.
@MainActor
@Observable
final class LibraryStore {
    /// Private, not `private(set)`. Settings used to read `state.outbox` to show
    /// a pending-writes count; with that gone, `snapshot` is the only thing
    /// anything outside needs, and narrowing this keeps the cache file's shape
    /// an implementation detail.
    private var state: CachedState

    private let cache: LocalCache

    var snapshot: LibrarySnapshot { state.snapshot }

    /// The last thing that happened, for the HUD to flash. Cleared by the HUD
    /// once it's been shown — see `StatusHUD`.
    ///
    /// **Published from the store rather than raised at each button.** Every
    /// status change already funnels through here, so this can't be forgotten
    /// at a call site the way an `onTapGesture` that also shows a toast can.
    private(set) var announcement: StatusAnnouncement?

    func clearAnnouncement() { announcement = nil }

    private func announce(_ text: String, _ symbol: String) {
        announcement = StatusAnnouncement(text: text, symbol: symbol)
    }

    init(cache: LocalCache = LocalCache()) {
        self.cache = cache
        // Load before the first frame so the app opens on real content rather
        // than an empty state that fills in a moment later.
        self.state = cache.load()
    }

    /// Replaces the entire library with one read back from a backup file.
    ///
    /// **Not a merge.** A restore says "this is the library", so keeping any of
    /// what was here would mean books the backup doesn't have surviving it.
    func adopt(_ snapshot: LibrarySnapshot) {
        state = CachedState(snapshot: snapshot)
        cache.save(state)
    }

    /// Applies a change and persists it. The only way library state changes.
    ///
    /// **Saving on every mutation, not on a timer or at background.** The file
    /// is small and this is now the only copy on the device — a crash between an
    /// edit and a deferred write would lose it outright, where before the server
    /// had it.
    private func mutate(_ mutation: Mutation) {
        state.snapshot.apply(mutation)
        cache.save(state)
    }

    /// The same, for a batch — **one save for the whole thing**, not one per
    /// book. The rule above is that a change reaches disk before the next thing
    /// happens, and a bulk edit is *one* change; writing the file once per book
    /// would keep the rule's letter and lose its point.
    private func mutate(_ mutations: [Mutation]) {
        guard !mutations.isEmpty else { return }
        for mutation in mutations { state.snapshot.apply(mutation) }
        cache.save(state)
    }

    // MARK: - Books

    func add(_ book: Book) {
        mutate(.upsertBook(book))
        announce("Added to Library", "books.vertical.fill")
    }

    func update(_ book: Book) {
        mutate(.upsertBook(book))
    }

    func delete(_ book: Book) {
        mutate(.deleteBook(book.id))
        announce("Removed", "trash.fill")
    }

    /// Puts a book on the to-read list, or takes it off — the dropdown's
    /// `Mark as "Want to Read"` and `Remove from "Want to read"`.
    ///
    /// Only the flag moves. The book's shelf is derived from its sessions, so
    /// neither direction can change what the book *is*: a finished book you
    /// unqueue is still finished, with its rating and review intact.
    ///
    /// Clearing the flag is a no-op for a book with no sessions — `isOnToReadList`
    /// queues those regardless — which is why the menu doesn't offer it there.
    /// Owned or not — the one fact about a book that says nothing about
    /// reading it, so it touches no session and can't move a shelf.
    ///
    /// **No `announce`**, unlike every other action here. The HUD exists for
    /// changes with no visible result; this one's result is the button you just
    /// pressed, which has already changed under your thumb.
    func setOwned(_ book: Book, _ value: Bool) {
        var updated = book
        updated.owned = value
        mutate(.upsertBook(updated))
    }

    /// The same for a whole selection — Library's bulk **Mark as**.
    ///
    /// **This one does announce**, unlike its single-book sibling. Nothing in a
    /// Library row shows whether you own the book, so marking fifteen of them
    /// changes nothing you can see; the HUD is the only evidence it happened.
    ///
    /// Ids that name no book are skipped rather than failing the batch — the
    /// selection is pruned when the filter moves, but a book deleted from
    /// another screen while the sheet is up would otherwise take the action
    /// down with it.
    func setOwned(_ bookIDs: some Collection<UUID>, _ value: Bool) {
        let updated = bookIDs.compactMap { snapshot.book(id: $0) }.map { book -> Book in
            var updated = book
            updated.owned = value
            return updated
        }
        guard !updated.isEmpty else { return }
        mutate(updated.map(Mutation.upsertBook))
        announce(
            "\(updated.count) \(value ? "Owned" : "Unowned")",
            value ? "books.vertical.fill" : "circle"
        )
    }

    func setWantToRead(_ book: Book, _ value: Bool) {
        var updated = book
        updated.wantToRead = value
        mutate(.upsertBook(updated))
        announce(
            value ? "Want to Read" : "Off Your List",
            value ? "bookmark.fill" : "bookmark.slash.fill"
        )
    }

    // MARK: - Sessions

    /// Begins a reading session and takes the book off the to-read shelf.
    func startReading(_ book: Book) {
        guard snapshot.activeSession(for: book.id) == nil else { return }

        var updated = book
        updated.wantToRead = false
        mutate(.upsertBook(updated))
        mutate(.upsertSession(ReadingSession(bookID: book.id, startDate: Date())))
        announce("Started Reading", "book.fill")
    }

    /// Undoes having started a book: drops the in-progress session and puts the
    /// book back on the to-read list.
    ///
    /// **Deletes rather than abandons.** Abandoning records a judgement — "I
    /// gave up on this" — and lands the book on Did Not Finish, which is a
    /// different statement from "I hadn't really started yet". The only thing
    /// lost is that session's start date; it carried nothing else.
    ///
    /// Earlier sessions are untouched, so a re-read you backed out of stays
    /// finished *and* goes back on the list — the two facts are independent
    /// (see `isOnToReadList`).
    func moveBackToWantToRead(_ book: Book) {
        guard let active = snapshot.activeSession(for: book.id) else { return }
        mutate(.deleteSession(active.id))
        // Announced *after* `setWantToRead`, which raises one of its own — the
        // last one set is the one shown, and this is the truer description.
        setWantToRead(book, true)
        announce("Back on Your List", "arrow.uturn.backward")
    }

    /// Completes the active session. Rating and review are both optional, and
    /// can be filled in (or changed) later by editing the session.
    /// Completes a session.
    ///
    /// The dates are **required arguments, not defaulted**: nil is a meaningful
    /// value for `startDate` — a book marked "Already read" genuinely has no
    /// start — so a default would quietly erase a real one instead of leaving
    /// it alone.
    func finish(
        _ session: ReadingSession,
        startDate: Date?,
        finishDate: Date,
        rating: Double? = nil,
        review: String? = nil
    ) {
        var updated = session
        updated.startDate = startDate
        updated.finishDate = finishDate
        updated.didNotFinish = false
        updated.rating = rating
        updated.review = review?.isEmpty == true ? nil : review
        mutate(.upsertSession(updated))
        clearWantToRead(session.bookID)
        announce("Finished", "checkmark.circle.fill")
    }

    /// Marks the active session abandoned, dated today.
    ///
    /// The date is stamped rather than asked for — the abandon sheet has no
    /// picker, unlike the finish sheet — because you're setting the book down
    /// now. Editing the session afterwards can move it.
    ///
    /// This **used to store no finish date at all**, on the grounds that an
    /// abandoned book was never finished. True, but it left the card unable to
    /// say when you stopped. `isFinished` now carries that distinction instead,
    /// so the date is free to mean what it says.
    func abandon(_ session: ReadingSession, reason: String? = nil) {
        var updated = session
        updated.didNotFinish = true
        // Keeps an existing date rather than resetting it, so re-saving an
        // already-abandoned session from the editor doesn't quietly move it to
        // today.
        updated.finishDate = session.finishDate ?? Date()
        updated.didNotFinishReason = reason?.isEmpty == true ? nil : reason
        mutate(.upsertSession(updated))
        clearWantToRead(session.bookID)
        announce("Set Aside", "pause.circle.fill")
    }

    /// Builds the session for "Already read" — a completed session for a book
    /// finished at some point in the past. `startDate` stays nil because we
    /// genuinely don't know it: better an honest gap than an invented date.
    ///
    /// **Deliberately writes nothing.** The caller opens the finish sheet with
    /// this, and `finish` persists it — `upsertSession` appends when the id is
    /// new, and `finish` already clears `wantToRead` itself. Saving here
    /// instead would mean cancelling that sheet left behind a finished session
    /// nobody confirmed, and an undo path to rip it back out.
    func alreadyReadSession(for book: Book) -> ReadingSession {
        ReadingSession(bookID: book.id, startDate: nil, finishDate: Date())
    }

    func update(_ session: ReadingSession) {
        mutate(.upsertSession(session))
    }

    func delete(_ session: ReadingSession) {
        mutate(.deleteSession(session.id))
    }

    private func clearWantToRead(_ bookID: UUID) {
        guard var book = snapshot.book(id: bookID), book.wantToRead else { return }
        book.wantToRead = false
        mutate(.upsertBook(book))
    }
}

/// One line of "that worked" — what `StatusHUD` flashes after a status change.
///
/// **The `id` is what makes a repeat visible.** Doing the same thing twice
/// produces two equal announcements, and without a fresh identity the HUD's
/// task wouldn't restart and the second one would never appear.
struct StatusAnnouncement: Identifiable, Equatable, Sendable {
    let id = UUID()
    let text: String
    /// An SF Symbol name.
    let symbol: String

    static func == (a: StatusAnnouncement, b: StatusAnnouncement) -> Bool { a.id == b.id }
}
