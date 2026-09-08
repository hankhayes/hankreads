import SwiftUI

/// Keeps the keyboard's **Search key tappable while the field is empty**.
///
/// `UISearchTextField` ships with `enablesReturnKeyAutomatically` on, so UIKit
/// greys the Search key out the moment the field is empty and a tap produces
/// *nothing at all* — no submit ever reaches SwiftUI. That's why
/// `.onSubmit(of: .search)` can't dismiss the keyboard on an empty field by
/// itself, and why this exists rather than being a one-line handler.
///
/// **The field is handed over by the notification, not dug out of the view
/// hierarchy.** `UISearchTextField` is public API and so is the trait; walking
/// SwiftUI's UIKit internals to find the field would be the fragile version of
/// this, and the tab bar already taught this project that lesson.
///
/// The observer is scoped two ways. It's registered only while the screen
/// wearing it is on screen, and it ignores everything that isn't a
/// `UISearchTextField` — which in this app means Library's field and nothing
/// else, since `SearchView` builds its own `TextField` (a plain `UITextField`
/// underneath) rather than using `.searchable`.
private struct SearchReturnKeyAlwaysEnabled: ViewModifier {
    @State private var observer: (any NSObjectProtocol)?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard observer == nil else { return }
                observer = NotificationCenter.default.addObserver(
                    forName: UITextField.textDidBeginEditingNotification,
                    object: nil,
                    queue: .main
                ) { notification in
                    guard let field = notification.object as? UISearchTextField
                    else { return }
                    // UIKit posts this on the main thread and `queue: .main`
                    // pins it there, so this really is main-actor work — but
                    // the block is `@Sendable`, and a `UISearchTextField`
                    // can't cross into the assumption on its own.
                    let crossing = MainActorBox(field)
                    MainActor.assumeIsolated {
                        crossing.value.enablesReturnKeyAutomatically = false
                        // The keyboard is already up by now, so the key stays
                        // grey until the input view is rebuilt.
                        crossing.value.reloadInputViews()
                    }
                }
            }
            .onDisappear {
                observer.map(NotificationCenter.default.removeObserver)
                observer = nil
            }
    }
}

extension View {
    /// See `SearchReturnKeyAlwaysEnabled`. Apply to a screen with a
    /// `.searchable` field whose Search key has to work on an empty field.
    func searchReturnKeyAlwaysEnabled() -> some View {
        modifier(SearchReturnKeyAlwaysEnabled())
    }
}

/// A main-actor object carried through a `@Sendable` closure that is *already*
/// running on the main actor. Unchecked because the compiler can't see that;
/// the only thing that constructs one is a notification block pinned to
/// `queue: .main`, and it's unwrapped inside `MainActor.assumeIsolated`.
private struct MainActorBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
