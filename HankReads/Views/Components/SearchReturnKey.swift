import SwiftUI

/// Library's Search key: **tappable while the field is empty, and a ✓ while
/// it is** (the ✓ added 2026-11-04).
///
/// **Always tappable.** `UISearchTextField` ships with
/// `enablesReturnKeyAutomatically` on, so UIKit greys the Search key out the
/// moment the field is empty and a tap produces *nothing at all* — no submit
/// ever reaches SwiftUI. That's why `.onSubmit(of: .search)` can't dismiss the
/// keyboard on an empty field by itself.
///
/// **✓ while empty, 🔍 once something's typed.** On an empty field the key's
/// job is "I'm done here" (it leaves search), and the 🔍 said "search" when
/// there was nothing to search for. The owner asked for
/// `keyboard.chevron.compact.down` on the key; the keyboard is drawn by iOS and
/// the key only comes in fixed `UIReturnKeyType`s, and of the twelve (all
/// recorded on iOS 27) Done's ✓ is the closest. **`.submitLabel` doesn't reach
/// a `.searchable` field** — tried, the key stayed 🔍 — so the type is set here
/// on the `UISearchTextField` itself, and **`reloadInputViews()` is what makes
/// a change show** on a keyboard that's already up. It's only called when
/// emptiness actually flips, not on every keystroke.
///
/// **The field is handed over by the notification, not dug out of the view
/// hierarchy.** `UISearchTextField` is public API and so are the traits;
/// walking SwiftUI's UIKit internals to find the field would be the fragile
/// version of this, and the tab bar already taught this project that lesson.
///
/// The observers are scoped two ways. They're registered only while the screen
/// wearing this is on screen, and they ignore everything that isn't a
/// `UISearchTextField` — which in this app means Library's field and nothing
/// else, since `SearchView` builds its own `TextField` (a plain `UITextField`
/// underneath) rather than using `.searchable`. That screen gets the same ✓
/// from `.submitLabel`, which does reach a plain `TextField`.
private struct SearchReturnKey: ViewModifier {
    @State private var observers: [any NSObjectProtocol] = []

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard observers.isEmpty else { return }
                observers = [
                    UITextField.textDidBeginEditingNotification,
                    UITextField.textDidChangeNotification,
                ].map { name in
                    NotificationCenter.default.addObserver(
                        forName: name, object: nil, queue: .main
                    ) { notification in
                        guard let field = notification.object as? UISearchTextField
                        else { return }
                        let beginning = notification.name
                            == UITextField.textDidBeginEditingNotification
                        // UIKit posts these on the main thread and `queue:
                        // .main` pins them there, so this really is main-actor
                        // work — but the block is `@Sendable`, and a
                        // `UISearchTextField` can't cross into the assumption
                        // on its own.
                        let crossing = MainActorBox(field)
                        MainActor.assumeIsolated {
                            Self.fit(crossing.value, beginning: beginning)
                        }
                    }
                }
            }
            .onDisappear {
                observers.forEach(NotificationCenter.default.removeObserver)
                observers = []
            }
    }

    /// What the keyboard was last *drawn* with, which isn't the same as what
    /// the field says. **Something resets the field's `returnKeyType` to
    /// Search between keystrokes** (logged: set to Done on focus, read back as
    /// Search when the first letter arrived — on the field and its
    /// `UISearchBar` alike, so most likely SwiftUI refreshing the bar it
    /// owns). Comparing against the field would then see "already Search" when
    /// the first letter arrives and never redraw, leaving ✓ on a key that
    /// should now be 🔍. So this remembers what it last drew and compares
    /// against that. Main-actor, like everything that touches it.
    @MainActor private static var drawn: UIReturnKeyType?

    @MainActor
    private static func fit(_ field: UISearchTextField, beginning: Bool) {
        let type: UIReturnKeyType = (field.text ?? "").isEmpty ? .done : .search
        // A fresh focus is a fresh keyboard; whatever was drawn before is gone.
        guard beginning || type != drawn else { return }
        field.enablesReturnKeyAutomatically = false
        field.returnKeyType = type
        // The keyboard is already up by the time either notification arrives,
        // so the key keeps its old look until the input view is rebuilt —
        // which reads the type just set, before anything can reset it.
        field.reloadInputViews()
        drawn = type
    }
}

extension View {
    /// See `SearchReturnKey`. Apply to a screen with a `.searchable` field
    /// whose Search key has to work on an empty field.
    func searchReturnKey() -> some View {
        modifier(SearchReturnKey())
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
