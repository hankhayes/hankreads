import Foundation

/// How much of a book each row in Library shows — the *View* menu in that
/// screen's top-left corner (added 2026-09-07).
///
/// A **device preference in `UserDefaults`**, like `Appearance` and
/// `HomeLayout`: it says how this phone likes to look, not what's in the
/// library, so it stays out of the backup file and doesn't follow a restore.
///
/// **The raw values are persisted**, so they're spelled out rather than left to
/// the compiler and must not be renamed casually — a changed string reads as an
/// unknown value and silently drops the owner back to `.standard`.
enum LibraryRowStyle: String, CaseIterable, Identifiable {
    /// Cover on the left, shelf badge under the author. What Library has always
    /// drawn.
    case standard
    /// No cover, and the badge moves up beside the title and author instead of
    /// sitting under them. A row is then as tall as two lines of text rather
    /// than as tall as a cover, which is the whole point: more books per screen
    /// when you're scanning for one you already know the name of.
    case compact

    var id: Self { self }

    /// Named for **what you see**, not for which one is the default: "Covers"
    /// says what the mode gives you, where "Standard" only said it came first.
    var label: String {
        switch self {
        case .standard: "Covers"
        case .compact:  "Compact"
        }
    }

    /// Shown in the menu *and* on the button that opens it, which is what makes
    /// the current mode readable without opening anything.
    ///
    /// **Every name here is checked against the symbol set** rather than
    /// assumed — a name that doesn't exist renders as nothing at all, which is
    /// how `checklist.unfilled` was caught before it shipped.
    var symbol: String {
        switch self {
        case .standard: "iphone.app.switcher"
        case .compact:  "list.bullet"
        }
    }

    /// Shared by the screen that reads it and the menu that writes it — the
    /// same arrangement `HomeLayout` has with `EditHomeView`.
    static let storageKey = "libraryRowStyle"
}
