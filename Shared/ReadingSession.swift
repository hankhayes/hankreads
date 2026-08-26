import Foundation

/// One pass through a book. A book can have many, and they're all editable
/// and deletable after the fact.
///
/// The three terminal shapes:
/// - **active**    — `finishDate == nil`, `didNotFinish == false`
/// - **finished**  — `finishDate != nil` (rating/review optional)
/// - **abandoned** — `didNotFinish == true`, and *no* `finishDate` (per spec)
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
    var isFinished: Bool { finishDate != nil }

    /// Orders a book's sessions newest-first. A session with no dates at all
    /// (an "Already read" with the finish date cleared) sorts oldest.
    var sortDate: Date {
        finishDate ?? startDate ?? .distantPast
    }

    static let ratingRange: ClosedRange<Double> = 1.0...5.0
    static let ratingStep: Double = 0.5
}
