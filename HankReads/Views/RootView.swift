import SwiftUI

/// Home and Library as tabs, plus **search as a search-role tab** — which iOS 26
/// renders as its own button detached from the tab bar capsule.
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
/// ## Why the icon is static
///
/// A magnifying glass says what the button does on its own, so it doesn't need
/// to change state. That's just as well: **a tab item's label is rasterized into
/// a tab-bar image**, so no view-level animation runs there. A `plus` that
/// rotated 45° into an `xmark` was tried and simply snapped — see CLAUDE.md.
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

    /// Library's filter, owned up here so Home's "See N more" can light a chip
    /// on a screen it doesn't own. Its search text comes along for the ride —
    /// see `showEverything`, which clears it.
    @State private var libraryShelf: Shelf?
    @State private var librarySearch = ""

    enum TabItem: Hashable { case home, library, search }

    var body: some View {
        TabView(selection: tabSelection) {
            Tab("Home", systemImage: "house.fill", value: TabItem.home) {
                HomeView(path: $homePath, showEverything: showEverything)
            }

            Tab("Library", systemImage: "books.vertical.fill", value: TabItem.library) {
                LibraryView(
                    path: $libraryPath,
                    selectedShelf: $libraryShelf,
                    searchText: $librarySearch
                )
            }

            Tab("Search", systemImage: "magnifyingglass",
                value: TabItem.search, role: .search) {
                SearchView(onClose: closeSearch, onAdded: openAddedBook)
            }
        }
        // Above the tab bar and every sheet inside it — a status change can be
        // raised from anywhere, including a sheet that dismisses itself in the
        // same breath.
        .statusHUD(from: store)
    }

    /// Home's "See N more": open Library showing exactly that shelf.
    ///
    /// Three things have to be cleared or set for the chip to actually be
    /// *visible* on arrival, and missing any one lands you somewhere else
    /// entirely:
    ///
    /// - **the navigation stack**, or the tab restores whatever book detail was
    ///   pushed last and the list is never seen;
    /// - **the search text**, which Library keeps between visits and would
    ///   silently filter the shelf down;
    /// - **`lastBrowsedTab`**, because this assigns `selection` directly rather
    ///   than going through `tabSelection`, so closing search afterwards would
    ///   otherwise return to Home.
    private func showEverything(_ shelf: Shelf) {
        libraryPath = []
        librarySearch = ""
        libraryShelf = shelf
        lastBrowsedTab = .library
        selection = .library
    }

    private func closeSearch() {
        selection = lastBrowsedTab
    }

    /// Leaves search and lands on the new book's page.
    ///
    /// Assigns the path rather than appending: you arrive *at* the book you
    /// just added, and Back goes to the shelf — not to whatever detail page you
    /// happened to have open before searching.
    private func openAddedBook(_ bookID: UUID) {
        switch lastBrowsedTab {
        case .library: libraryPath = [bookID]
        default:       homePath = [bookID]
        }
        selection = lastBrowsedTab
    }

    /// Tapping the magnifying glass **again closes search**, rather than the tab
    /// bar's default of ignoring a tap on the already-selected tab.
    ///
    /// This has to go through a custom binding: SwiftUI publishes no
    /// re-selection callback (checked against the SDK — `TabSearchActivation`
    /// governs when the search *field* activates, not re-taps), so writing the
    /// same value back through the binding is the only place a second tap is
    /// observable.
    private var tabSelection: Binding<TabItem> {
        Binding(
            get: { selection },
            set: { new in
                if new == .search && selection == .search {
                    closeSearch()
                    return
                }
                // Remember the real tab so closing search returns where you were.
                if new != .search { lastBrowsedTab = new }
                selection = new
            }
        )
    }
}
