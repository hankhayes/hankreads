import SwiftUI

/// Every book under a search field and a row of chips, newest first — by finish
/// date on Finished, by date added everywhere else.
///
/// It started as a placeholder — "a plain sorted list of everything rather than
/// an empty screen" — and grew the chips (2026-09-02), the year menu and the
/// newest-first order (2026-09-04), Finished's own order (2026-09-06), the
/// count under the list, and the View menu (2026-09-07). **Sorting and grouping
/// are what's still missing**; the order is fixed in `ordered(_:on:finishedIn:)`
/// with no way to change it from here — and the View menu is where the control
/// for it belongs when it arrives.
struct LibraryView: View {
    /// Owned by `RootView` so adding a book can push straight to its details.
    @Binding var path: [UUID]

    @Environment(LibraryStore.self) private var store

    /// What `RootView` wants done to the filter or the search field: a jump in
    /// from Home or an author link, or the Library re-tap. Applied in
    /// `apply(_:)`; never written back. See `LibraryRequest` for why this
    /// screen's search state can't live up there.
    let request: LibraryRequest?

    /// Shelf, year and search text in one value — see `LibraryFilter`, which is
    /// in `Shared/` along with the query it drives so the filtering can be
    /// exercised without a simulator.
    ///
    /// **Owned here** (2026-11-04). It used to be bound from `RootView` so Home's
    /// "See N more" could replace it, and that still happens, but as a
    /// `LibraryRequest`: the search field writes the query, and a write that
    /// travels up to `RootView` mid-animation is what made the title jump.
    @State private var filter = LibraryFilter()

    /// Whether the search field is presented and what's selected in it. Owned
    /// here for the same reason as `filter`; the re-tap that focuses it arrives
    /// as a request.
    @State private var search = LibrarySearch()

    /// The last request applied, so a re-render handing in the same one again
    /// (equal, but `onChange(initial:)` on a re-created view would still see
    /// it) doesn't land twice.
    @State private var appliedRequest: UUID?

    /// Standard rows or compact ones. Persisted, so the choice survives a
    /// relaunch — it's a preference about how you read a list, not a mode you
    /// re-pick each visit.
    @AppStorage(LibraryRowStyle.storageKey) private var rowStyle: LibraryRowStyle = .standard

    /// Default order, or A–Z by author. Persisted for the same reason the row
    /// style is, and **stored rather than kept in `LibraryFilter`** — see
    /// `LibrarySort`, which explains why a jump in from Home mustn't reset it.
    @AppStorage(LibrarySort.storageKey) private var sort: LibrarySort = .standard

    /// Focus for the search field. **`.searchable`'s `isPresented` can't do
    /// this job alone**: a field with text in it is usually already presented,
    /// so asking for that again is a no-op — see `LibrarySearch.focusRequest`.
    @FocusState private var fieldFocused: Bool

    /// Selection mode, driven by the **Edit** button (added 2026-09-07).
    ///
    /// `EditMode` rather than a `Bool` of our own because it's what `List`
    /// reads: putting the environment value into edit mode is what makes the
    /// rows grow their checkboxes and start reporting selection instead of
    /// following their links. Nothing draws a circle by hand.
    @State private var editMode: EditMode = .inactive

    /// The books ticked so far. **Ids, not books** — a `Book` copied out of the
    /// store goes stale the moment anything edits it, and the actions this is
    /// being built for will look each one up again anyway.
    @State private var selection: Set<UUID> = []

    /// The only sheet this screen presents, so `isPresented` is safe here —
    /// the rule that bites is *sibling* presenters, which is why Home, with two,
    /// uses `.sheet(item:)`.
    @State private var showingSettings = false

    private var books: [Book] {
        store.snapshot.books(matching: filter, sortedBy: sort)
    }

    private var isEditing: Bool { editMode.isEditing }

    /// While search is open the chips are the section header, which a plain
    /// list pins, so they stay under the field as the results scroll. The
    /// rest of the time they're the first row and scroll away with the title.
    private var chipsPinned: Bool { search.isPresented }

    /// Carries out what `RootView` asked for, once.
    ///
    /// `.show` replaces the whole filter rather than assigning a field, which
    /// is the "can't half-do it" property `LibraryFilter.showing(_:)` exists
    /// for, and puts search away so the jump lands on a list rather than a
    /// keyboard. `.focusSearch` is the re-tap.
    private func apply(_ request: LibraryRequest?) {
        guard let request, request.id != appliedRequest else { return }
        appliedRequest = request.id
        switch request.kind {
        case .show(let newFilter):
            filter = newFilter
            search.dismiss()
        case .focusSearch:
            search.focus()
        }
    }

    /// In or out of selection mode.
    ///
    /// **Leaving empties the selection**, deliberately: ticks that survive a
    /// trip out of the mode are ticks you've forgotten about by the time you
    /// come back, and every action this is heading towards is one you'd rather
    /// re-confirm than inherit.
    private func toggleEditing() {
        if isEditing {
            editMode = .inactive
            selection = []
        } else {
            editMode = .active
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            // **Nil unless you're editing**, which is the whole fix for a
            // regression this caused: a `List` handed a selection binding takes
            // the row taps for itself, so tapping a book highlighted it instead
            // of opening it. The initialiser takes an *optional* binding for
            // exactly this, and nil means the list behaves as it always did.
            List(selection: isEditing ? $selection : nil) {
                if store.snapshot.books.isEmpty {
                    ContentUnavailableView(
                        "Nothing here yet",
                        systemImage: "books.vertical",
                        description: Text("Books you add will show up here.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 380)
                    .listRowSeparator(.hidden)
                } else {
                    Section {
                        // An ordinary first row, not a section header: headers pin
                        // in a `.plain` list, and these are meant to scroll away
                        // with the large title. **Except while searching**, when
                        // they move into the header below and pin under the field.
                        if !chipsPinned {
                            filterBar
                                .listRowInsets(EdgeInsets())
                                .listRowSeparator(.hidden)
                                // Not a book, so not selectable — and marking it
                                // says so to the list rather than leaving it to
                                // guess, which is also what keeps its chips
                                // tappable while the rows around it are being
                                // ticked.
                                .selectionDisabled()
                        }

                        // **Always a row, never inserted.** Adding a row and
                        // entering edit mode are two different mechanisms — a data
                        // -source batch update and the list's editing transition —
                        // and the list runs them one after the other, so the band
                        // slid in smoothly and the checkboxes snapped in behind it.
                        // A row that's always there only changes *height*, which is
                        // part of the same pass as the checkboxes, so the two move
                        // together. Zero height is genuinely zero here because this
                        // list already lifts `defaultMinListRowHeight` to 0.
                        selectionBar
                            .frame(height: isEditing ? nil : 0)
                            .opacity(isEditing ? 1 : 0)
                            .clipped()
                            .accessibilityHidden(!isEditing)
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                            .selectionDisabled()

                        if books.isEmpty {
                            emptyResult
                                .frame(maxWidth: .infinity, minHeight: 280)
                                .listRowSeparator(.hidden)
                        } else {
                            ForEach(books) { book in
                                NavigationLink(value: book.id) {
                                    LibraryRow(
                                    book: book,
                                    shelf: store.snapshot.shelf(for: book),
                                    style: rowStyle
                                )
                                }
                                .bookContextMenu(bookID: book.id)
                            }

                            countFooter
                                .selectionDisabled()
                        }
                    } header: {
                        // **While searching, the chips pin under the field**
                        // (2026-11-04, the owner's ask): a plain list pins its
                        // section header, so the results scroll beneath them.
                        // Swapping row for header happens at the moment search
                        // opens or closes, when the two sit in the same place,
                        // so nothing visibly moves. Empty otherwise, and an
                        // empty header takes no room.
                        if chipsPinned {
                            filterBar
                                .listRowInsets(EdgeInsets())
                        }
                    }
                }
            }
            .listStyle(.plain)
            // **The chips row is short because of this.** A plain list row has
            // a ~44pt floor whatever it contains, which the chips sit well
            // under — trimming their padding alone did nothing. Safe to set for
            // the whole list: a book row is as tall as its 44pt-wide cover, and
            // the empty states carry explicit `minHeight`s.
            .environment(\.defaultMinListRowHeight, 0)
            // What turns the rows into checkboxes. Held here rather than taken
            // from an `EditButton` so that leaving the mode can also empty the
            // selection — see `endEditing`.
            .environment(\.editMode, $editMode)
            // **Selection is pruned to what's on screen.** Narrow the chips
            // after ticking a few books and the ones that scroll away would
            // otherwise stay selected invisibly, which is a bulk action about
            // to touch books you can't see. Dropping them is the safe half of
            // that trade: you can always tick them again.
            .onChange(of: filter) { _, _ in
                guard isEditing else { return }
                selection.formIntersection(Set(books.map(\.id)))
            }
            // `initial` because a jump can be the thing that first shows this
            // tab: See N more on a fresh launch creates the view with the
            // request already set.
            .onChange(of: request, initial: true) { _, new in apply(new) }
            .navigationTitle("Library")
            // Matches Home: standard large title that collapses on scroll. See
            // HomeView for why it comes from `.navigationTitle` rather than a
            // `ToolbarItem`.
            .toolbarTitleDisplayMode(.large)
            // Back to the native field now that there's a navigation bar to put
            // it in — `.searchable` renders *into* that bar, which is why this
            // had to be a hand-built field while the bar was hidden.
            // **`isPresented` is what makes the re-tap work**, and it's the
            // same overload deliberately *not* used for the author jump: that
            // one wants the name in the field and the results visible, and
            // presenting programmatically raises the keyboard over them. Here
            // the keyboard is the entire point — you tapped in order to type —
            // so the same behaviour flips from wrong to right. The author jump
            // leaves this `false` and is unaffected.
            .searchable(text: $filter.query, isPresented: $search.isPresented,
                        prompt: "Title or author")
            // **The title stays put while searching** (2026-11-04, the owner's
            // pick). By default search hides the navigation bar, and on iOS 27
            // the large title doesn't ride up with it: it snaps 16 pt left in a
            // single frame and fades. That happens with a bare `.searchable` and
            // nothing else, so it's the system's, not ours. A toolbar
            // `.largeTitle` item was tried too and just vanishes in one frame.
            // Keeping the bar means nothing moves: the field stays under the
            // title and the keyboard rises.
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            // What highlights the old query on the way in. Native since iOS 26
            // — the alternative was watching `UITextField.textDidBeginEditing`
            // and reaching for the `UISearchTextField` behind the modifier.
            .searchSelection($search.selection)
            .searchFocused($fieldFocused)
            // Tapping Search on an **empty** field leaves search altogether:
            // nothing was typed, so there's no result to stay for, and being
            // parked in an empty field with no keyboard is the state you were
            // trying to get out of.
            //
            // With a query it only puts the keyboard away. Dismissing outright
            // would take the field — and on some paths the query with it — so
            // the list you just searched for would vanish along with the
            // keyboard. Cancel is still the way to clear a search.
            .onSubmit(of: .search) {
                fieldFocused = false
                let typed = filter.query.trimmingCharacters(in: .whitespacesAndNewlines)
                if typed.isEmpty { search.dismiss() }
            }
            // Without this the Search key is dead on an empty field, so the one
            // case that needs it most — nothing typed, keyboard in the way —
            // can't dismiss. It also shows ✓ instead of 🔍 while the field is
            // empty, since that's what the key does then. See the modifier.
            .searchReturnKey()
            // The re-tap lands here. Both are set: `isPresented` for a field
            // that isn't active yet, focus for one that is — with text in it,
            // search is usually still presented and only the keyboard is gone,
            // which is the case that did nothing before.
            .onChange(of: search.focusRequest) { _, _ in
                search.isPresented = true
                fieldFocused = true
            }
            // **Selected on arrival, not on request.** Taking focus resets the
            // selection, so a range set a render earlier is thrown away. Gated
            // on `selectsAll` so tapping into the field by hand still puts the
            // caret where you tapped.
            //
            // Clearing on the way out matters as much: a `TextSelection` holds
            // `String.Index`es into the text it was built from, and Cancel
            // empties the field.
            .onChange(of: fieldFocused) { _, focused in
                guard focused else {
                    search.selection = nil
                    return
                }
                guard search.selectsAll else { return }
                search.selectsAll = false
                search.selection = LibrarySearch.selectingAll(of: filter.query)
            }
            // Mirrors Home's, deliberately identical — same symbol, same
            // placement, same label — so the gear is in the same corner
            // whichever tab you're on. Unlike Home's Edit button it's shown even
            // on an empty library: the backup folder is worth setting up before
            // there's anything to back up.
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // Absent on an empty library, like Home's Edit button:
                    // there's nothing to select, and a control that can't do
                    // anything is worse than no control.
                    if !store.snapshot.books.isEmpty {
                        Button(isEditing ? "Done" : "Edit") {
                            withAnimation { toggleEditing() }
                        }
                    }
                }

                // Left of the gear, not right of it: **the gear keeps the
                // corner** it has on Home, so the one control both tabs share
                // stays in the same place. Trailing items are laid out in
                // declaration order, so this one being first puts it inboard.
                ToolbarItem(placement: .topBarTrailing) {
                    // A `Picker` inside a `Menu` is the system's own
                    // list-with-a-checkmark — the same choice the year chip
                    // made, and the reason neither draws a tick by hand.
                    //
                    // Still a menu rather than a button that toggles: **this is
                    // where sorting and grouping go** when they arrive.
                    Menu {
                        Picker("Rows", selection: $rowStyle) {
                            ForEach(LibraryRowStyle.allCases) { style in
                                Label(style.label, systemImage: style.symbol)
                                    .tag(style)
                            }
                        }
                    } label: {
                        // **The button names the mode you're in**, rather than
                        // saying "View" and making you open it to find out.
                        // `.titleAndIcon` because a toolbar label otherwise
                        // decides for itself, and the icon alone doesn't say
                        // which of the two you're looking at.
                        Label(rowStyle.label, systemImage: rowStyle.symbol)
                            .labelStyle(.titleAndIcon)
                    }
                    .accessibilityLabel("View: \(rowStyle.label)")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            // No `.refreshable`, same as Home — see HomeView for why.
            .navigationDestination(for: UUID.self) { BookDetailsView(bookID: $0) }
        }
    }

    /// The band that appears under the chips in selection mode.
    ///
    /// **Its own row rather than a `.safeAreaInset`**, for the same reason the
    /// chips are a row: an inset bar changes the top safe area as the large
    /// title collapses, which resizes it mid-scroll and leaves the list unable
    /// to settle. See *Two APIs that look right and aren't*.
    ///
    /// **And it's a row that never comes and goes** — see where it's used. It's
    /// collapsed to nothing outside edit mode instead, so entering the mode is
    /// one animation rather than two in a queue.
    ///
    /// It scrolls away with the chips, which is the trade — but selection is a
    /// mode you enter deliberately and the button is one flick away.
    private var selectionBar: some View {
        // **Not one big button any more.** It was, while the circle was the
        // only thing in here; a `Menu` inside a `Button`'s label never receives
        // its own taps — the same trap as a `Button` inside a `NavigationLink`,
        // which this project has hit before.
        HStack(spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { toggleSelectAll() }
            } label: {
                Image(systemName: allSelected ? "checkmark.circle.fill" : "circle")
                    // `.subheadline` is 15pt at default sizing; this is that
                    // plus two, arrived at a point at a time — the circle read
                    // small on its own. Spelled as a fixed size because there's
                    // no relative way to ask for one point.
                    .font(.system(size: 17))
                    .foregroundStyle(allSelected ? Color.accentColor : Color.secondary)
                    // Padded out so the target is a thumb rather than a glyph,
                    // which matters more now that the band isn't the button.
                    // The trailing 5 is also the gap before *Mark as* — the
                    // stack's own spacing sits on top of it — which is why
                    // tightening that gap happens here, a point at a time.
                    .padding(.vertical, 4)
                    .padding(.trailing, 5)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // Nothing readable left in the label, so VoiceOver gets this.
            .accessibilityLabel(allSelected ? "Deselect all" : "Select all")

            // **Owned is the whole menu for now**, and it's a menu rather than
            // two buttons because that's where the rest of the bulk actions go.
            // The icons match the toggle on BookDetails, so the same fact looks
            // the same in both places.
            //
            // Beside the circle rather than across the band: the two are one
            // thought — tick some books, do something to them — and the count
            // is a readout, not a control, so it's what gets pushed away.
            Menu("Mark as") {
                Button {
                    store.setOwned(selection, true)
                } label: {
                    Label("Owned", systemImage: "books.vertical.fill")
                }
                Button {
                    store.setOwned(selection, false)
                } label: {
                    Label("Unowned", systemImage: "circle")
                }
            }
            .font(.subheadline.weight(.medium))
            // A bulk action with nothing ticked is a no-op that looks like a
            // bug; the app's rule is never to offer a control that does nothing.
            .disabled(selection.isEmpty)

            Spacer(minLength: 8)

            // What you've got so far, so the count doesn't depend on counting
            // ticks down the screen.
            Text("\(selection.count) selected")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground))
    }

    /// Whether every book **currently listed** is ticked. The filter is part of
    /// the question: "all" means what you can see, which is the same rule the
    /// pruning in `body` follows.
    private var allSelected: Bool {
        !books.isEmpty && Set(books.map(\.id)).isSubset(of: selection)
    }

    private func toggleSelectAll() {
        let listed = Set(books.map(\.id))
        if listed.isSubset(of: selection) {
            selection.subtract(listed)
        } else {
            selection.formUnion(listed)
        }
    }

    /// How many books the list is showing — **what's on screen, not what's in
    /// the library**, so it answers the question the chips just raised: filter
    /// to Finished and 2026 and it says how many that was.
    ///
    /// An ordinary last row rather than a `Section` footer: a `.plain` list
    /// gives a footer the same pinning behaviour as a header, and this is meant
    /// to sit at the end of the books and scroll off with them. It's absent when
    /// the list is empty, where the empty state already says so in more words.
    private var countFooter: some View {
        Text(LibraryFilter.countLabel(books.count))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            // **Asymmetric on purpose — don't tidy this into `.vertical`.** The
            // gap above already carries the last row's own padding and its
            // separator, so equal padding lands the label closer to the tab bar
            // than to the books it's counting, and it reads as attached to the
            // bar rather than to the list.
            .padding(.top, 14)
            .padding(.bottom, 36)
            .listRowSeparator(.hidden)
    }

    /// One chip per shelf, scrolling sideways. Sits at the top of the list and
    /// **scrolls away with the large title** — it isn't pinned.
    ///
    /// Each chip is a **`Toggle`**, so it stays a toggle to VoiceOver, wearing
    /// `ChipToggleStyle` — see there for why the stock `.button` style wasn't
    /// enough.
    ///
    /// ## Two APIs that look right and aren't
    ///
    /// **`.safeAreaBar(edge: .top)`** (iOS 26) was built first and breaks
    /// against a large navigation title, in two ways worth writing down so it
    /// doesn't get re-tried: its bar material paints **over the large title**,
    /// so the word "Library" reads as sitting behind glass; and the top
    /// safe-area inset *changes as the title collapses*, so the bar resizes
    /// mid-scroll, the scroll view chases it with a content-inset adjustment,
    /// and the list **stutters on the way back up and can't settle at the top**.
    ///
    /// **`.searchScopes`** is the wrong shape — a *segmented* picker, which
    /// doesn't scroll and would squeeze four titles this long into one phone
    /// width, and every `SearchScopeActivation` only shows it **while search is
    /// active**, where these need to be there all the time.
    ///
    /// A plain row in the list is neither: nothing touches the safe area, and
    /// the chips ride the content the way the title does.
    private var filterBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                sortChip

                statusChip

                // Immediately after the status chip, whose Finished it belongs
                // to — a sub-filter of one choice inside that menu, appearing
                // and disappearing with it.
                yearChip

                ForEach(Shelf.libraryChips, id: \.self) { shelf in
                    Toggle(shelf.title, isOn: binding(for: shelf))
                        .toggleStyle(.chip)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    /// How the list is ordered — **first in the row**, before anything that
    /// says which books are in it (added 2026-09-08). Sorting applies to
    /// whatever the chips leave, so it reads left to right in the order it
    /// happens.
    ///
    /// **The glyph carries the word.** "Default" alone doesn't say default
    /// *what*, and "Sort: Default" is two words too long for a row that
    /// already scrolls; `arrow.up.arrow.down` names the control, so the text is
    /// free to be the current choice. Unlit while that choice is the default,
    /// like every other chip nobody has touched.
    ///
    /// **A–Z only, no Z–A.** Reversing is the kind of option that doubles a
    /// menu to answer a question nobody asks of their own library.
    private var sortChip: some View {
        let isOn = sort != .standard
        return Menu {
            Picker("Sort", selection: sortBinding) {
                ForEach(LibrarySort.allCases, id: \.self) { option in
                    Text(option.label).tag(option)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.arrow.down")
                Text(sort == .standard ? "Sort" : sort.label)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .chipStyled(isOn: isOn)
        }
        // See `yearChip`: a menu tints its own label, which would repaint the
        // chip's text accent-blue.
        .tint(isOn ? Color(.systemBackground) : .primary)
        .menuOrder(.fixed)
        .accessibilityLabel("Sort by")
        .accessibilityValue(sort.label)
    }

    /// **Animated, like the chips**, because this reorders rows that are
    /// already on screen — the one filter control whose effect is entirely
    /// motion, and the one where cutting to the new order would look like a
    /// different list rather than the same one rearranged.
    private var sortBinding: Binding<LibrarySort> {
        Binding(
            get: { sort },
            set: { new in
                withAnimation(.snappy(duration: 0.25)) { sort = new }
            }
        )
    }

    /// Finished, Want to read or Did not finish — **one chip with a menu, not
    /// three toggles** (changed 2026-09-08).
    ///
    /// The three are mutually exclusive by construction (`shelf(for:)` returns
    /// one answer), and three chips implied otherwise while eating the whole
    /// row. Reads "Any status" until you narrow it, which is the honest name
    /// for no filter — the old row said that by having nothing lit, which is
    /// only legible if you know the chips are one-at-a-time.
    ///
    /// **Unlit while it says "Any status"**, like a chip nobody has tapped, and
    /// solid once it's narrowing — the same signal the flag chips beside it
    /// give, so the row still reads at a glance as "what's on".
    ///
    /// A `Picker`, not a stack of buttons: that's what draws the checkmark
    /// against the current choice for free. Sentence-cased through
    /// `filterTitle` — see there for why a menu doesn't take Home's Title Case.
    private var statusChip: some View {
        let status = selectedStatus
        return Menu {
            Picker("Status", selection: statusBinding) {
                Text("Any status").tag(Shelf?.none)
                ForEach(Shelf.statusFilters, id: \.self) { shelf in
                    Text(shelf.filterTitle).tag(Shelf?.some(shelf))
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(status?.filterTitle ?? "Any status")
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .chipStyled(isOn: status != nil)
        }
        // See `yearChip`: a menu tints its own label, which would repaint the
        // chip's text accent-blue.
        .tint(status != nil ? Color(.systemBackground) : .primary)
        .menuOrder(.fixed)
    }

    /// The lit shelf, but **only when it's one of the three this menu offers**.
    ///
    /// `filter.shelf` is one field holding either a status or a flag, so with
    /// Owned lit the menu is showing no status — and saying "Any status" is
    /// exactly right: nothing is narrowing by status. Handing `Owned` to the
    /// picker instead would give it a selection it has no row for, which draws
    /// as a blank label.
    private var selectedStatus: Shelf? {
        filter.shelf.flatMap { Shelf.statusFilters.contains($0) ? $0 : nil }
    }

    /// Picking a status clears whichever flag chip was lit, and vice versa —
    /// one filter at a time, unchanged from when all five were chips. It goes
    /// through `select(_:)` so the year can't survive leaving Finished.
    private var statusBinding: Binding<Shelf?> {
        Binding(
            get: { selectedStatus },
            set: { shelf in
                withAnimation(.snappy(duration: 0.2)) { filter.select(shelf) }
            }
        )
    }

    /// The one chip that opens a menu instead of toggling — hence the chevron,
    /// which is the only thing telling you it isn't a toggle.
    ///
    /// **Only on screen while Finished is lit** (`offersYear`), and clearing
    /// that chip clears the year with it — see `LibraryFilter.select(_:)`, which
    /// owns that rule so this view and the model can't disagree about it.
    ///
    /// **A `Picker` inside the `Menu`, not a list of buttons**: that's what
    /// draws the checkmark against the current year for free.
    ///
    /// Only years you actually finished a book in are offered (see
    /// `finishedYears`), so the menu can't filter to nothing — and it's absent
    /// until there's a year to pick, the same rule the dropdown menus follow.
    @ViewBuilder
    private var yearChip: some View {
        let years = store.snapshot.finishedYears
        if filter.offersYear, !years.isEmpty {
            let isOn = filter.year != nil
            Menu {
                Picker("Year", selection: yearBinding) {
                    Text("All years").tag(Int?.none)
                    ForEach(years, id: \.self) { year in
                        // `String(year)`, never `Text(year)` or interpolation:
                        // an `Int` formats with grouping and the menu would
                        // read "2,026".
                        Text(String(year)).tag(Int?.some(year))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(filter.year.map(String.init) ?? "All years")
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .chipStyled(isOn: isOn)
            }
            // A menu colours its label with the tint, which would otherwise
            // override the chip's own foreground and leave the text accent-blue
            // — the same trap the action button's chevron fell into.
            .tint(isOn ? Color(.systemBackground) : .primary)
            // Newest year first, top to bottom, rather than flipped when the
            // menu opens upward.
            .menuOrder(.fixed)
        }
    }

    private var yearBinding: Binding<Int?> {
        Binding(
            get: { filter.year },
            set: { year in
                withAnimation(.snappy(duration: 0.2)) { filter.year = year }
            }
        )
    }

    /// One at a time: lighting a chip unlights whichever was lit, and tapping
    /// the lit one clears it back to everything.
    ///
    /// **No "All" chip.** Unlighting the current one already means all, and a
    /// chip that clears its neighbours rather than joining them would behave
    /// unlike every other chip in the row.
    private func binding(for shelf: Shelf) -> Binding<Bool> {
        Binding(
            get: { filter.shelf == shelf },
            set: { isOn in
                withAnimation(.snappy(duration: 0.2)) {
                    filter.select(isOn ? shelf : nil)
                }
            }
        )
    }

    /// Nothing matched. Which of the two reasons it is decides what to say, and
    /// more importantly what to offer — a filter you forgot is on looks
    /// identical to a search with no hits, and only one of them has a fix.
    @ViewBuilder
    private var emptyResult: some View {
        if !filter.query.trimmed.isEmpty {
            ContentUnavailableView.search(text: filter.query)
        } else {
            ContentUnavailableView {
                Label("No books here", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text(emptyDescription)
            } actions: {
                // Clears both chips, not just the shelf — with two of them, "no
                // books" no longer names its own cause.
                Button("Show all books") {
                    withAnimation(.snappy(duration: 0.2)) { filter = LibraryFilter() }
                }
            }
        }
    }

    /// Names whichever chips are lit, since either one alone can empty the list
    /// and the fix is different for each.
    ///
    /// A year with no shelf is impossible — the year chip only exists under
    /// Finished — so there's no case for it.
    private var emptyDescription: String {
        if let year = filter.year { "Nothing finished in \(String(year))." }
        else if let shelf = filter.shelf { "Nothing on \(shelf.title)." }
        else { "Nothing here." }
    }
}

/// Black on grey, inverting to white on black when lit.
///
/// **This started as the stock `.toggleStyle(.button)` and had to stop.** That
/// style picks its own fill and label colours from the tint, and the ask here is
/// a specific pair the system doesn't offer: a neutral grey chip that turns
/// solid. The `Toggle` itself is kept rather than dropping to a `Button`, so
/// the row still reports as a toggle with an on/off state to VoiceOver.
///
/// The colours are **semantic, not literal black and white** — `.primary`
/// against `.systemBackground` — so the pair inverts in dark mode instead of
/// painting a black chip onto a black screen.
private struct ChipToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { configuration.isOn.toggle() }
        } label: {
            configuration.label.chipStyled(isOn: configuration.isOn)
        }
        // `.plain`, or the enclosing style paints a second background behind
        // the capsule.
        .buttonStyle(.plain)
    }
}

extension ToggleStyle where Self == ChipToggleStyle {
    fileprivate static var chip: ChipToggleStyle { .init() }
}

/// The chip's whole look, in one place because **two different controls wear
/// it**: the shelf toggles and the year menu, which have to be
/// indistinguishable apart from the chevron.
private struct ChipStyle: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isOn ? Color(.systemBackground) : .primary)
            .background(isOn ? Color.primary : Color(.secondarySystemFill), in: .capsule)
    }
}

extension View {
    fileprivate func chipStyled(isOn: Bool) -> some View {
        modifier(ChipStyle(isOn: isOn))
    }
}

/// One book in Library, in whichever of the two shapes the *View* menu picked.
///
/// **The two aren't one layout with things hidden.** Compact doesn't just drop
/// the cover — the badge moves out from under the author and over to the
/// trailing edge, because a badge left below the text keeps the row two lines
/// tall and saves nothing. Hiding the cover also means no image is requested
/// for a row you're scrolling past, which is the quiet half of what makes the
/// mode feel lighter.
/// Whether you own the book, beside its shelf chip in a Library row.
///
/// **Deliberately not a control.** The toggle lives on Book Details; a second
/// place to change it would mean a tap target inside a row whose whole surface
/// is already a link to that screen — and in edit mode, one that competes with
/// selecting the row. It borrows the toggle's two symbols so the row and the
/// details screen say the same thing the same way.
private struct OwnedIndicator: View {
    let owned: Bool

    var body: some View {
        Image(systemName: owned ? "books.vertical.fill" : "circle")
            .font(.caption2.weight(.medium))
            .foregroundStyle(owned ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
            // Takes the chip's height rather than guessing at one: a flexible
            // child is proposed the stack's height, and the chip is what sets
            // it. So this can never be what makes a row taller.
            .frame(maxHeight: .infinity)
            .accessibilityLabel(owned ? "Owned" : "Not owned")
    }
}

private struct LibraryRow: View {
    let book: Book
    let shelf: Shelf
    let style: LibraryRowStyle

    @ViewBuilder
    var body: some View {
        switch style {
        case .standard: standardRow
        case .compact:  compactRow
        }
    }

    private var standardRow: some View {
        HStack(alignment: .top, spacing: 12) {
            BookCover(book: book, width: 44)

            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Text(book.authorLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    ShelfBadge(shelf: shelf)
                    OwnedIndicator(owned: book.owned)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var compactRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                // **One line each here**, unlike the two the standard row
                // allows the title: a row that wraps is a row that isn't
                // compact, and the point of the mode is a predictable height.
                Text(book.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(book.authorLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            // Pushes the badge to the trailing edge and gives the title
            // somewhere to truncate rather than shoving the badge off-screen.
            Spacer(minLength: 8)

            // Leading here, trailing in the standard row: both put it on the
            // *inside* of the chip, so the chip keeps the edge it aligns to —
            // the text column's left in one, the row's right in the other.
            HStack(spacing: 6) {
                OwnedIndicator(owned: book.owned)
                ShelfBadge(shelf: shelf)
            }
        }
        .padding(.vertical, 2)
    }
}
