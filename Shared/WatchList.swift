import Foundation

/// What the watch app shows: every book you want to read and **don't own**,
/// A–Z by author (added 2026-09-13).
///
/// **The phone decides everything and the watch only draws it.** Which books,
/// in what order, with the author written how — all settled here, so the watch
/// never needs to know what a session or a shelf is, and a change to the rules
/// is a phone-only rebuild.
///
/// Title and author and nothing else. No ids, no covers, no dates: the watch
/// has no way to act on a book, and WatchConnectivity's application context
/// tops out around 65 KB. Measured: a row with a 40-character title and a
/// 32-character author encodes to ~96 bytes, so even long rows leave room for
/// about 650 books — on a list that's only a slice of the library.
struct WatchList: Codable, Sendable, Equatable {
    struct Row: Codable, Sendable, Equatable {
        var title: String
        /// Surname first — "Steinbeck, John" — so the name the list is sorted by
        /// is the one you read first, and the one that survives truncation.
        var author: String
    }

    var rows: [Row]

    /// The one key in the application context. **The list travels as JSON
    /// `Data`** rather than as nested dictionaries: a context has to be property
    /// list types, and `Data` is one, so the Codable type stays the single
    /// definition of the shape on both ends.
    private static let contextKey = "watchList"

    /// Compact, not `WireFormat`'s pretty-printed encoder — this has a size
    /// ceiling, and indentation would spend a third of it on spaces.
    func applicationContext() throws -> [String: Any] {
        [Self.contextKey: try JSONEncoder().encode(self)]
    }

    /// Nil for a context that isn't a list — including an empty dictionary,
    /// which is what a watch that has never heard from the phone reads back.
    init?(applicationContext context: [String: Any]) {
        guard let data = context[Self.contextKey] as? Data,
              let list = try? JSONDecoder().decode(WatchList.self, from: data)
        else { return nil }
        self = list
    }

    init(rows: [Row]) {
        self.rows = rows
    }
}

extension LibrarySnapshot {
    /// The watch's list, derived from the snapshot.
    ///
    /// **Built from Library's own query**, not a parallel one: Want to Read here
    /// means exactly what the chip means (a list, so a finished book put back on
    /// it counts — see `isOnToReadList`), and the order is Library's *Author
    /// A–Z*, particles and all. Only the ownership filter is new.
    var watchList: WatchList {
        WatchList(rows: books(matching: .showing(.wantToRead), sortedBy: .author)
            .filter { !$0.owned }
            .map { WatchList.Row(title: $0.title, author: $0.authorLineSurnameFirst) })
    }
}
