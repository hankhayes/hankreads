import Foundation
import Observation

/// The app's single source of truth on the phone.
///
/// Every mutation follows the same path: **apply locally → queue in the outbox
/// → save → sync in the background.** The UI updates immediately and never
/// waits on the network; the mac mini catches up when it can. That's what makes
/// the app usable with no signal, which for a reading log is most of the time
/// it matters.
@MainActor
@Observable
final class LibraryStore {
    private(set) var state: CachedState
    private(set) var isSyncing = false
    private(set) var lastSyncedAt: Date?
    /// Surfaced in Settings. Never blocks the UI — a failed sync just means the
    /// outbox stays put and we try again.
    private(set) var syncError: String?

    var settings: ServerSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            Task { await sync() }
        }
    }

    private let cache: LocalCache
    private let client: SyncClient

    var snapshot: LibrarySnapshot { state.snapshot }
    var hasPendingWrites: Bool { !state.outbox.isEmpty }

    init(cache: LocalCache = LocalCache(), client: SyncClient = SyncClient()) {
        self.cache = cache
        self.client = client
        // Load before the first frame so the app opens on real content rather
        // than an empty state that fills in a moment later.
        self.state = cache.load()
        self.settings = .load()
    }

    // MARK: - Sync

    /// Pushes queued writes and adopts the server's canonical library.
    func sync() async {
        guard settings.isConfigured, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        // Loop until the outbox is actually empty. Several actions mutate more
        // than once (starting a session writes the book *and* the session), and
        // each `mutate` kicks off its own sync that the `isSyncing` guard drops
        // — so without draining here, the second write would sit unsent until
        // the next launch.
        repeat {
            // Snapshot what we're about to send. More writes can be queued
            // while this request is in flight, and those must survive.
            let sending = state.outbox

            do {
                let canonical = try await client.sync(
                    mutations: sending,
                    since: state.snapshot.version,
                    settings: settings
                )

                // Drop exactly the mutations the server acknowledged — by
                // count, not by clearing the outbox, which would silently
                // discard anything queued mid-flight.
                state.outbox.removeFirst(min(sending.count, state.outbox.count))

                // Canonical server state, then replay whatever is still pending
                // on top so the UI doesn't visibly regress those edits.
                var merged = canonical
                merged.apply(state.outbox)
                state.snapshot = merged

                cache.save(state)
                lastSyncedAt = Date()
                syncError = nil
            } catch {
                // Leave the outbox intact and try again later.
                syncError = error.localizedDescription
                return
            }
        } while !state.outbox.isEmpty
        // Terminates: each pass removes everything it sent, so the loop only
        // repeats when new writes arrived during the request.
    }

    /// Applies a change locally and queues it. The only way library state
    /// changes on the phone.
    private func mutate(_ mutation: Mutation) {
        state.snapshot.apply(mutation)
        state.outbox.append(mutation)
        cache.save(state)
        Task { await sync() }
    }

    // MARK: - Books

    func add(_ book: Book) {
        mutate(.upsertBook(book))
    }

    func update(_ book: Book) {
        mutate(.upsertBook(book))
    }

    func delete(_ book: Book) {
        mutate(.deleteBook(book.id))
    }

    /// Explicitly shelve as "want to read". Used by the dropdown, including the
    /// "Read again → Want to read" case on an already-finished book.
    func setWantToRead(_ book: Book, _ value: Bool) {
        var updated = book
        updated.wantToRead = value
        mutate(.upsertBook(updated))
    }

    // MARK: - Sessions

    /// Begins a reading session and takes the book off the to-read shelf.
    func startReading(_ book: Book) {
        guard snapshot.activeSession(for: book.id) == nil else { return }

        var updated = book
        updated.wantToRead = false
        mutate(.upsertBook(updated))
        mutate(.upsertSession(ReadingSession(bookID: book.id, startDate: Date())))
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
    }

    /// Marks the active session abandoned. Per the spec this logs **no**
    /// finish date — an abandoned book was never finished, and recording one
    /// would make it read as completed everywhere else.
    func abandon(_ session: ReadingSession, reason: String? = nil) {
        var updated = session
        updated.didNotFinish = true
        updated.finishDate = nil
        updated.didNotFinishReason = reason?.isEmpty == true ? nil : reason
        mutate(.upsertSession(updated))
        clearWantToRead(session.bookID)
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
