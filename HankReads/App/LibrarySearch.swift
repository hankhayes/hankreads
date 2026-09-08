import SwiftUI

/// Whether Library's search field is focused, and what's selected inside it.
///
/// Several fields in one value for the same reason `LibraryFilter` holds three:
/// **"focus the field with what's already in it selected" is one operation**,
/// and split across separate `@State`s it's one a caller can half-do.
/// `RootView` owns it because the gesture that raises it — a second tap on the
/// Library tab — is only observable there.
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
