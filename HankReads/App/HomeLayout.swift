import Foundation

/// Which shelves Home draws, and in what order.
///
/// Home used to be `Shelf.sections`, a hard-coded `[.finished, .wantToRead]`.
/// This replaces it with a stored preference the owner edits in `EditHomeView`.
///
/// Lives under `HankReads/App/` beside `Appearance`, not in `Shared/`. Both are
/// **device preferences, not library data**: they're kept in `UserDefaults`, so
/// they aren't in the backup file and don't follow a restore to a new phone.
/// That's the same deal `Appearance` has, and it's the right one — the layout
/// says how this phone likes to look, and takes one screen to redo.
struct HomeLayout: Equatable, Sendable {
    /// **Every `Shelf`, exactly once**, top to bottom — hidden ones included, so
    /// unticking a shelf and re-ticking it puts it back where it was rather than
    /// at the end. `init` is the only way to build one and it guarantees this.
    private(set) var order: [Shelf]

    /// The subset actually drawn. Everything else is arranged but not shown.
    ///
    /// **A set, not a flag on each row, and not a selection.** The edit screen
    /// draws its own tick rather than letting `List` supply one, so nothing here
    /// is a selection in the UI sense — see `EditHomeView` for why that
    /// distinction is the whole point.
    var visible: Set<Shelf>

    /// Normalises whatever it's handed, because it's also the decode path.
    ///
    /// Duplicates are dropped and missing cases are **appended** rather than
    /// rejected: a `Shelf` added after a layout was stored has to land
    /// somewhere, and the end of the list is where it does the least harm. It
    /// arrives hidden, since `visible` names what's shown rather than what
    /// isn't — a new shelf appearing on Home uninvited is the worse surprise.
    init(order: [Shelf], visible: Set<Shelf>) {
        var normalized: [Shelf] = []
        for shelf in order where !normalized.contains(shelf) {
            normalized.append(shelf)
        }
        for shelf in Shelf.allCases where !normalized.contains(shelf) {
            normalized.append(shelf)
        }
        self.order = normalized
        self.visible = visible
    }

    /// The sections Home draws, in the order it draws them.
    var visibleOrder: [Shelf] { order.filter(visible.contains) }

    func isVisible(_ shelf: Shelf) -> Bool { visible.contains(shelf) }

    /// Shows a hidden shelf or hides a shown one. **One shelf, never a batch** —
    /// there is no multi-select here and nothing that acts on several at once.
    mutating func toggle(_ shelf: Shelf) {
        if visible.contains(shelf) {
            visible.remove(shelf)
        } else {
            visible.insert(shelf)
        }
    }

    /// Where a drag ends up: the finished order, top to bottom.
    ///
    /// **Takes the whole permutation rather than offsets.** There was a
    /// `move(fromOffsets:toOffset:)` here, matching SwiftUI's `.onMove` — whose
    /// `toOffset` indexes the list *before* anything moves, so it needed both an
    /// index conversion and a harness comparing it against SwiftUI's own across
    /// 826 drags. `UITableView` hands back a plain post-move permutation
    /// instead, so the conversion and the arithmetic it needed are simply gone.
    ///
    /// Running it back through `init` re-checks every-shelf-exactly-once on the
    /// way in, so a drag can't corrupt the order even if the caller is wrong.
    mutating func reorder(_ newOrder: [Shelf]) {
        self = HomeLayout(order: newOrder, visible: visible)
    }

    /// **Exactly what Home did before this screen existed** — Currently Reading
    /// on top, then Finished, then Want to Read, with Did Not Finish arranged
    /// last and hidden.
    ///
    /// The old `Shelf.sections` left DNF out with a comment saying Home is for
    /// what you're reading and what's next, not a standing reminder of what you
    /// gave up on. That stops being a rule here and becomes a default: it's
    /// still off, but it's one tick away.
    static let `default` = HomeLayout(
        order: [.currentlyReading, .finished, .wantToRead, .didNotFinish,
                .owned, .unowned],
        visible: [.currentlyReading, .finished, .wantToRead]
    )

    /// Shared by `HomeView`, which renders it, and `EditHomeView`, which edits
    /// it. Both hold `@AppStorage` on this key, which is what makes an edit show
    /// up on Home behind the sheet rather than on the next launch.
    static let storageKey = "homeLayout"

    /// **Spelled out, not synthesised.** A `RawRepresentable` whose `RawValue`
    /// is `Equatable` gets a free `==` from the standard library, and that
    /// operator — not a memberwise one — is what satisfies an `Equatable`
    /// conformance declared alongside it. Equality was therefore string
    /// comparison of the encoded JSON, which made it only as stable as
    /// `JSONEncoder`'s key order (see `rawValue`). Two identical layouts
    /// compared unequal about a quarter of the time; the layout harness caught
    /// it, intermittently, which is exactly how this kind of bug shows up.
    static func == (a: HomeLayout, b: HomeLayout) -> Bool {
        a.order == b.order && a.visible == b.visible
    }
}

/// **The `RawValue` is JSON**, because that's what `@AppStorage` can hold: it
/// stores `String`-backed `RawRepresentable`s and nothing else composite.
///
/// Going through `Stored`, whose fields are `[String]`, is the load-bearing
/// part. Decoding straight into `[Shelf]` **throws on the whole array** the
/// moment one raw value is unrecognised — rename or retire a case and every
/// stored layout becomes undecodable at once. `compactMap` drops the stranger
/// and keeps the rest, and `init(order:visible:)` fills the gap back in.
extension HomeLayout: RawRepresentable {
    private struct Stored: Codable {
        var order: [String]
        var visible: [String]
    }

    /// Nil on anything unreadable, which is how `@AppStorage` is told to fall
    /// back to `.default`.
    init?(rawValue: String) {
        guard let data = rawValue.data(using: .utf8),
              let stored = try? JSONDecoder().decode(Stored.self, from: data)
        else { return nil }

        self.init(
            order: stored.order.compactMap(Shelf.init(rawValue:)),
            visible: Set(stored.visible.compactMap(Shelf.init(rawValue:)))
        )
    }

    var rawValue: String {
        // `visible` written in `order`'s order rather than the set's, which has
        // none — otherwise the stored string churns between identical layouts.
        let stored = Stored(
            order: order.map(\.rawValue),
            visible: visibleOrder.map(\.rawValue)
        )
        // **`.sortedKeys` is load-bearing.** `JSONEncoder` does not otherwise
        // promise key order, and it genuinely varies run to run — the same
        // layout encoding as `{"order":…,"visible":…}` one moment and the
        // reverse the next. That churns `@AppStorage` (this string is compared
        // to decide whether to write) and, before the explicit `==` above, made
        // equality itself unstable.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(stored),
              let json = String(data: data, encoding: .utf8)
        else { return "" }
        return json
    }
}
