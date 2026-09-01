import Foundation

/// One pass through a book. A book can have many, and they're all editable
/// and deletable after the fact.
///
/// The three terminal shapes:
/// - **active**    — `finishDate == nil`, `didNotFinish == false`
/// - **finished**  — `finishDate != nil`, `didNotFinish == false`
/// - **abandoned** — `didNotFinish == true`, `finishDate` = when you set it down
///
/// An abandoned session **used to carry no `finishDate` at all**. It does now
/// (2026-08-30): a book you gave up on still stopped on a particular day, and
/// that day is what "Set aside on …" reports. The consequence is that
/// `finishDate != nil` no longer means *completed* — see `isFinished`, and be
/// careful writing any new check against the raw date.
///
/// Sessions abandoned before that change still have none, so every reader of
/// `finishDate` has to tolerate its absence on a DNF.
struct ReadingSession: Codable, Sendable, Identifiable, Hashable {
    var id: UUID
    var bookID: UUID

    /// Optional because "Already read" logs a session for a book finished at
    /// some unremembered point in the past.
    var startDate: Date?
    var finishDate: Date?
    var didNotFinish: Bool

    /// 1.0...5.0 in 0.5 steps. Half-steps are exactly representable in binary
    /// floating point, so `Double` is safe here.
    var rating: Double?
    var review: String?
    var didNotFinishReason: String?

    init(
        id: UUID = UUID(),
        bookID: UUID,
        startDate: Date? = Date(),
        finishDate: Date? = nil,
        didNotFinish: Bool = false,
        rating: Double? = nil,
        review: String? = nil,
        didNotFinishReason: String? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.startDate = startDate
        self.finishDate = finishDate
        self.didNotFinish = didNotFinish
        self.rating = rating
        self.review = review
        self.didNotFinishReason = didNotFinishReason
    }

    var isActive: Bool { finishDate == nil && !didNotFinish }

    /// **Completed**, not merely over. The `!didNotFinish` half is load-bearing:
    /// an abandoned session carries an end date too, so the date alone would
    /// file every book you gave up on under Finished.
    var isFinished: Bool { finishDate != nil && !didNotFinish }

    /// Calendar days the read spans — how long it took, or how long it's been
    /// going. Nil when there's nothing honest to report: no start date (every
    /// "Already read" session), or a session abandoned rather than read through,
    /// where the span is time the book sat unread as much as anything.
    var elapsedDays: Int? {
        guard !didNotFinish, let startDate else { return nil }
        guard let end = isActive ? Date() : finishDate else { return nil }
        let calendar = Calendar.current
        // Whole days between *calendar* days, not 24-hour periods: starting at
        // 11pm and finishing at 1am the next night is two days of reading, and
        // counting elapsed hours would call it one.
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: startDate),
            to: calendar.startOfDay(for: end)
        ).day
        // Dates are editable, so a finish before a start is reachable and would
        // otherwise render as a negative span.
        return days.map { max(0, $0) }
    }

    /// Orders a book's sessions newest-first. A session with no dates at all
    /// (an "Already read" with the finish date cleared) sorts oldest.
    var sortDate: Date {
        finishDate ?? startDate ?? .distantPast
    }

    /// The granularity of a rating — half a star. `StarRating` rounds to it and
    /// uses it as the floor, so a drag can't land on zero.
    ///
    /// There was a `ratingRange` beside this, `1.0...5.0`, unused since the
    /// initial commit: the ceiling is written as a literal `5.0` where it's
    /// needed and the floor is this. Don't reintroduce it without a caller.
    static let ratingStep: Double = 0.5
}
