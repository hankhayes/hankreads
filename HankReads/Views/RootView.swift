import SwiftUI
import UIKit

/// Home and Library as tabs, plus **adding a book as a tab the system detaches
/// from the capsule** — `role: .search` on iOS 26, `role: .prominent` on 27.
///
/// ## Why the role depends on the OS (2026-11-03)
///
/// **iOS 27 stopped detaching a plain search tab.** It now detaches one tab,
/// the *prominent* one (`UITabBarController.prominentTabIdentifier`), and a
/// search tab only gets that by default when it auto-activates a search field
/// (`automaticallyActivatesSearch`). `SearchView` draws its own `TextField`, so
/// on 27 the plus fell back into the capsule as a third tab, label and all.
/// `TabRole.prominent` (new in 27) asks for the detached slot outright.
/// Confirmed in the iOS 27.0 simulator: `.search` draws inside the capsule,
/// `.prominent` draws the separate circle. 26 has no `.prominent`, so it keeps
/// `.search`, which still detaches there.
///
/// **The fade went with it.** 26's search tab cross-fades in and out; a
/// prominent tab switches like any other tab, which is a hard cut. There's no
/// API for a tab switch's animation, so `fadingSearch` puts it back on 27 the
/// way `Appearance` repaints: a cross-dissolve on the window around the
/// selection change. See CLAUDE.md.
///
/// ## Why `role: .search`
///
/// Adding a book started as an ordinary third tab whose selection was
/// intercepted and never committed. Functionally fine, but the tab bar is UIKit
/// underneath and **animates its selection capsule toward whatever you tap**
/// before SwiftUI sees the binding, so the highlight visibly slid over on every
/// press. Nothing suppresses that from SwiftUI.
///
/// `TabRole.search` is the system's own answer: the search tab is laid out
/// *outside* the capsule as a separate button, so there is no capsule travel to
/// suppress and no geometry for us to guess at. A hand-rolled floating button
/// was tried first and needed hard-coded offsets to line up with a floating bar
/// the system positions itself — this needs none.
///
/// ## Why it's a plus, and why there's no second button
///
/// The detached button reads **`plus`** (2026-09-07), not a magnifying glass:
/// what it opens is Open Library, and the only thing you can do there is add a
/// book. The role is about *placement* — it's what puts the button outside the
/// capsule — not about what the screen does.
///
/// Searching your **own** library is a different question, and it's answered by
/// **re-tapping Library** rather than by a second button. Only one tab can hold
/// the detached slot: a second `role: .search` tab falls back *into* the
/// capsule (measured on iOS 26 in a throwaway probe app, and
/// `.tabPlacement(.pinned)` doesn't move it; on 27 the slot is explicitly one
/// `prominentTabIdentifier`), where intercepting its selection brings back the capsule
/// slide this design exists to avoid. A long press isn't an option either —
/// `Tab` takes no gestures, and reaching the bar's UIKit internals to add one
/// is exactly the fight that produced the two failures above.
///
/// The icon doesn't animate, and doesn't need to: **a tab item's label is
/// rasterized into a tab-bar image**, so no view-level animation runs there. A
/// `plus` that rotated 45° into an `xmark` was tried and simply snapped — see
/// CLAUDE.md.
struct RootView: View {
    @Environment(LibraryStore.self) private var store

    @State private var selection: TabItem = .home
    /// Where to return to when search is dismissed or a book is added.
    @State private var lastBrowsedTab: TabItem = .home

    /// The browsing tabs' navigation stacks live here, not inside the tabs,
    /// because adding a book has to push its details onto whichever one we're
    /// about to return to.
    @State private var homePath: [UUID] = []
    @State private var libraryPath: [UUID] = []

    /// What Library should do next to its own filter and search field: Home's
    /// "See N more", an author link, or the Library re-tap, which are the
    /// three things that start here and land there.
    ///
    /// **A request, not Library's state.** Library's filter and search used to
    /// live up here as bindings, and every write the search field made, ✕
    /// above all, re-rendered this view mid-animation and made the large title
    /// jump. See `LibraryRequest`. Nothing on Library writes back to this view.
    @State private var libraryRequest: LibraryRequest?

    enum TabItem: Hashable { case home, library, search }

    var body: some View {
        TabView(selection: tabSelection) {
            Tab("Home", systemImage: "house.fill", value: TabItem.home) {
                HomeView(path: $homePath, showEverything: showEverything)
            }

            Tab("Library", systemImage: "books.vertical.fill", value: TabItem.library) {
                LibraryView(path: $libraryPath, request: libraryRequest)
            }

            // Titled for what it does rather than for the role it wears. The
            // detached button draws no label — the title is what VoiceOver
            // reads, and "Search" beside a plus would be a riddle.
            Tab("Add a book", systemImage: "plus",
                value: TabItem.search, role: addTabRole) {
                SearchView(onClose: closeSearch, onAdded: openAddedBook)
            }
        }
        // Above the tab bar and every sheet inside it — a status change can be
        // raised from anywhere, including a sheet that dismisses itself in the
        // same breath.
        .statusHUD(from: store)
        // Handed down rather than threaded through initialisers: the view that
        // raises this is `BookDetailsView`, two levels below and reachable from
        // *both* browsing stacks, so passing a closure would mean a parameter
        // on Home and Library that neither of them uses.
        .environment(\.showAuthor, showAuthor)
    }

    /// What puts the plus outside the capsule — a different role per OS; see
    /// the type's doc.
    private var addTabRole: TabRole {
        if #available(iOS 27, *) {
            return .prominent
        } else {
            return .search
        }
    }

    /// Home's "See N more": open Library showing exactly that shelf.
    ///
    /// Three things have to be cleared or set for the chip to actually be
    /// *visible* on arrival, and missing any one lands you somewhere else
    /// entirely:
    ///
    /// - **the navigation stack**, or the tab restores whatever book detail was
    ///   pushed last and the list is never seen;
    /// - **every other filter**, which Library keeps between visits — a
    ///   leftover search or year chip would silently filter the shelf down.
    ///   `LibraryFilter.showing(_:)` is a whole new value for exactly this
    ///   reason: it can't forget one the way three assignments could. It goes
    ///   down as a `.show` request, which also puts search away: a jump that
    ///   inherited a focused field would land with the keyboard over the list
    ///   it was asked to show.
    /// - **`lastBrowsedTab`**, because this assigns `selection` directly rather
    ///   than going through `tabSelection`, so closing search afterwards would
    ///   otherwise return to Home.
    private func showEverything(_ shelf: Shelf) {
        libraryPath = []
        libraryRequest = LibraryRequest(.show(.showing(shelf)))
        lastBrowsedTab = .library
        selection = .library
    }

    /// Tapping an author on a book's page: Library, searching for that name.
    ///
    /// Clears the same three things as `showEverything` and for the same
    /// reasons, with one difference — `libraryPath = []` here also pops the
    /// book you tapped *from*, when it was pushed on Library's own stack. That's
    /// the point: you asked to see the author's other books, and they're on the
    /// list behind it.
    ///
    /// Home's stack is left alone deliberately. Tapping an author from a book
    /// opened on Home shouldn't quietly unwind Home behind your back — going
    /// back there should land where you left it.
    private func showAuthor(_ name: String) {
        libraryPath = []
        // `.show` puts search away, which matters most here: the whole design
        // of this jump is the name *in* the field with the books visible
        // behind it, not a keyboard.
        libraryRequest = LibraryRequest(.show(.searching(author: name)))
        lastBrowsedTab = .library
        selection = .library
    }

    private func closeSearch() {
        fadingSearch { selection = lastBrowsedTab }
    }

    /// Going into or out of search, with the cross-fade iOS 26 gave the search
    /// tab for free and 27's prominent tab doesn't.
    ///
    /// UIKit snapshots the window as it was and dissolves to whatever the change
    /// renders, the same mechanism `Appearance.apply` uses. That's why this
    /// works around a SwiftUI state change: the new tab is drawn before the
    /// frame is committed, and the transition fades between the two. The tab bar
    /// fades with everything else, which is what the old one did too. The
    /// keyboard is in its own window, so it still slides.
    ///
    /// 0.25s: the old fade finished inside `SearchView`'s 300ms wait before it
    /// focuses its field. On 26 the change is made bare, since the system is
    /// already fading and a second dissolve would be stacked on top of it.
    private func fadingSearch(_ change: @escaping () -> Void) {
        guard #available(iOS 27, *),
              let window = UIApplication.shared.connectedScenes
                  .compactMap({ $0 as? UIWindowScene })
                  .flatMap(\.windows)
                  .first(where: \.isKeyWindow)
        else {
            change()
            return
        }
        UIView.transition(
            with: window,
            duration: 0.25,
            options: [.transitionCrossDissolve, .allowAnimatedContent],
            animations: change
        )
    }

    /// Leaves search and lands on the new book's page.
    ///
    /// Assigns the path rather than appending: you arrive *at* the book you
    /// just added, and Back goes to the shelf — not to whatever detail page you
    /// happened to have open before searching.
    private func openAddedBook(_ bookID: UUID) {
        fadingSearch {
            switch lastBrowsedTab {
            case .library: libraryPath = [bookID]
            default:       homePath = [bookID]
            }
            selection = lastBrowsedTab
        }
    }

    /// **Both re-taps live here**, because a second tap on the selected tab is
    /// otherwise ignored by the tab bar.
    ///
    /// This has to go through a custom binding: SwiftUI publishes no
    /// re-selection callback (checked against the SDK — `TabSearchActivation`
    /// governs when the search *field* activates, not re-taps), so writing the
    /// same value back through the binding is the only place a second tap is
    /// observable.
    ///
    /// - Tapping the **plus** again closes search and returns you where you
    ///   were.
    /// - Tapping **Library** again focuses its search field, **with whatever
    ///   is already typed selected** — the way in to searching your own books,
    ///   chosen over a second tab bar button because only one button can sit
    ///   outside the capsule (see the type's doc). A re-tap moves no capsule, so
    ///   there's nothing to animate around.
    ///   **A pushed book gets popped first**, matching what a re-tap means
    ///   everywhere else on iOS: focusing a field on a screen buried under a
    ///   detail page would be a keyboard rising over nothing. Search is then
    ///   the tap after that.
    private var tabSelection: Binding<TabItem> {
        Binding(
            get: { selection },
            set: { new in
                if new == .search && selection == .search {
                    closeSearch()
                    return
                }
                if new == .library && selection == .library {
                    if libraryPath.isEmpty {
                        // Which text gets selected is decided by Library at
                        // the moment its field takes focus, not here: focusing
                        // resets the selection, so a range set before the field
                        // has focus is thrown away.
                        libraryRequest = LibraryRequest(.focusSearch)
                    } else {
                        libraryPath = []
                    }
                    return
                }
                // Remember the real tab so closing search returns where you were.
                if new != .search { lastBrowsedTab = new }
                // Into search, or out of it by tapping Home or Library, fades;
                // Home ↔ Library stays the ordinary instant tab switch.
                if new == .search || selection == .search {
                    fadingSearch { selection = new }
                } else {
                    selection = new
                }
            }
        )
    }
}

/// Opening Library on one author's name, from wherever a name is tappable.
///
/// A closure in the environment rather than a parameter, following `dismiss`
/// and `openURL`: the caller is `BookDetailsView`, which is pushed onto Home's
/// stack *and* Library's, and neither of those views has anything to do with
/// the action beyond being in the way of it.
///
/// The default does nothing, so a preview or a stray host renders a name that
/// simply doesn't respond — `RootView` is the only thing that fills it in.
extension EnvironmentValues {
    @Entry var showAuthor: (String) -> Void = { _ in }
}
