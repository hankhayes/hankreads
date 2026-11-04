import SwiftUI

/// Whether Library's search field is focused, and what's selected inside it.
///
/// Several fields in one value for the same reason `LibraryFilter` holds three:
/// **"focus the field with what's already in it selected" is one operation**,
/// and split across separate `@State`s it's one a caller can half-do.
///
/// **`LibraryView` owns it** (since 2026-11-04; it used to be `RootView`
/// state handed down as a binding). The gesture that raises it, a second tap on
/// the Library tab, is still only observable in `RootView`, so that arrives as
/// a `LibraryRequest` instead. See there for why nothing about search may live
/// above Library.
struct LibrarySearch {
    /// Whether search is *active*: field expanded, Cancel showing. **Not the
    /// same as focused**, which is the whole reason `focusRequest` exists.
    var isPresented = false

    /// Nil is an ordinary caret. **Indices point into the field's current
    /// text**, so this is set at the moment the field takes focus and cleared
    /// when it loses it — a range built against "Tolstoy" means nothing once
    /// the field says "Tolkien".
    var selection: TextSelection?

    /// Bumped, not set, by `focus()`.
    ///
    /// **This is what the first version got wrong.** A field with text in it is
    /// usually still presented — you scrolled the keyboard away, but Cancel is
    /// right there — so `isPresented = true` changed nothing and the re-tap did
    /// nothing. Text in the field was exactly the case that failed. A counter
    /// always changes, and Library turns it into `.searchFocused`, which raises
    /// the keyboard on a field that's already on screen.
    private(set) var focusRequest = 0

    /// Set between the re-tap and the field actually taking focus, then
    /// consumed. Gated so that tapping into the field **by hand** still places
    /// a caret where you tapped rather than selecting everything.
    var selectsAll = false

    /// Focus the field, with whatever is already typed **selected**, so the next
    /// keystroke replaces the old search instead of extending it (added
    /// 2026-09-07). An empty field just gets the caret.
    ///
    /// The alternative — clearing the field on the way in — throws away a query
    /// you might have wanted to keep; a selection lets you replace it *or* tap
    /// once to keep it.
    mutating func focus() {
        selectsAll = true
        isPresented = true
        focusRequest += 1
    }

    /// What the jumps into Library do: land with the list visible and no
    /// keyboard. See `RootView.showEverything` / `showAuthor`.
    mutating func dismiss() {
        selectsAll = false
        isPresented = false
        selection = nil
    }

    /// Everything in the field, selected — or a plain caret when there's
    /// nothing to select.
    static func selectingAll(of text: String) -> TextSelection? {
        text.isEmpty ? nil : TextSelection(range: text.startIndex..<text.endIndex)
    }
}

/// Something `RootView` asks Library to do to its own filter and search
/// field: the jumps in (Home's *See N more*, tapping an author) and the
/// Library re-tap.
///
/// **One-way on purpose (2026-11-04).** Library's filter and search state used
/// to be `RootView` `@State` bound down, so every write the search field made
/// re-rendered `RootView` and the `TabView` under it. Tapping ✕ makes two such
/// writes in the middle of UIKit's dismiss animation: `isPresented` going
/// false, and the query emptying. That re-render disturbs the navigation bar
/// mid-flight, and the large title came down *below* the search field, then
/// snapped back above it. Moving the same binding into `LibraryView`'s own
/// state made it clean, which pins the cause on the trip upward rather than on
/// the binding. So the state lives in Library, and `RootView` only ever sends
/// a request down. Nothing comes back.
///
/// A request carries an `id`, so asking for the same thing twice is still a
/// change `onChange` sees, and Library remembers the last one it applied so a
/// re-render never applies it twice.
struct LibraryRequest: Equatable {
    enum Kind: Equatable {
        /// Replace the whole filter and put search away, landing on the list.
        case show(LibraryFilter)
        /// Focus the search field with its text selected: the re-tap.
        case focusSearch
    }

    let kind: Kind
    let id = UUID()

    init(_ kind: Kind) { self.kind = kind }
}
