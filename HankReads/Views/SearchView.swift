import SwiftUI
import Observation

/// Open Library search, run **when you press Search** — not as you type.
///
/// **Submit-only since 2026-11-04** (the owner's call). It was search-as-you-
/// type behind a 300 ms debounce, so any pause mid-word ("crim") searched for
/// what was in the field, and with Open Library taking 3.5–9.5 s to answer,
/// results for half a word turned up while you were still typing. Live results
/// bought little at that speed. Now typing does nothing but edit the field, and
/// the keyboard's 🔍 key runs the search (it shows ✓ on an empty field, where
/// it leaves instead — see `SearchView.submit`).
///
/// Each search still cancels the previous one outright, so only the latest can
/// ever land.
@MainActor
@Observable
final class BookSearchModel {
    /// What's in the field. **Typing doesn't search.** Emptying the field does
    /// clear everything, since the results no longer belong to anything on
    /// screen, and any edit drops the "keep typing" note, which was about the
    /// text you've just changed.
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            needsMore = false
            // Editing the field mid-lookup means you've moved on; without this
            // the looked-up book's picker would open over your typing.
            if isSearching, lookupISBN != nil { clear() }
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                clear()
            }
        }
    }

    /// The language filter, and the **only** thing that writes it — the edition
    /// picker reads the same key through `@AppStorage`, which observes the
    /// defaults store and so sees a change made here.
    ///
    /// It lives on the model rather than in `@AppStorage` on the view because
    /// the search that has to be re-run when it changes is here.
    var language: SearchLanguage {
        didSet {
            guard language != oldValue else { return }
            UserDefaults.standard.set(language.rawValue, forKey: SearchLanguage.storageKey)
            // Re-runs the search whose results are on screen, in the new
            // language — a menu pick is a deliberate act, like pressing Search.
            // Nothing searched yet means nothing to re-run, and it's the
            // *searched* text, not whatever has been typed since.
            // An ISBN names one edition, so language has no say in it.
            if let searchedQuery, lookupISBN == nil { run(searchedQuery) }
        }
    }

    init() {
        // Unset must mean English, not "any" — `?? ""` would decode to `.any`
        // and quietly turn the filter off on a fresh install.
        language = UserDefaults.standard.string(forKey: SearchLanguage.storageKey)
            .flatMap(SearchLanguage.init(rawValue:)) ?? .default
    }

    private(set) var results: [OpenLibraryClient.EditionChoice] = []
    private(set) var isSearching = false
    private(set) var errorMessage: String?
    private(set) var hasSearched = false

    /// The text the results on screen were searched for. Not the same as
    /// `query` once you type after searching, which is why "No results for…"
    /// reads this rather than the field.
    private(set) var searchedQuery: String?

    /// Set when Open Library won't take the query: under three letters, or a
    /// lone very common word. The screen says "keep typing" rather than
    /// nothing, because a press that silently does nothing reads as a dead key.
    private(set) var needsMore = false

    /// The ISBN behind what's on screen, scanned or typed, or nil for a search
    /// by words.
    private(set) var lookupISBN: String?

    private var searchTask: Task<Void, Never>?
    private let client = OpenLibraryClient()

    /// Back to a blank slate — after a book is added, and on Cancel.
    ///
    /// Search is a **tab**, not a sheet, so this model outlives closing it —
    /// without an explicit reset the next visit reopens on the last query and
    /// its stale results.
    ///
    /// **`language` is deliberately not reset.** It's a preference, not part of
    /// a query — clearing it would mean re-picking English on every search.
    func reset() {
        query = ""
        clear()
    }

    /// Whether Open Library will take this query at all (2026-11-04).
    ///
    /// Measured against the live API with the app's own request: one or two
    /// characters return **HTTP 422, "Query too short, must be at least 3
    /// characters"**. Spaces don't count toward the three: "a b" (three
    /// characters, two letters) came back **HTTP 500 after 10 s**. Below the
    /// line nothing is sent and the screen says to keep typing.
    static func isSearchable(_ trimmed: String) -> Bool {
        trimmed.filter { !$0.isWhitespace }.count >= 3
    }

    /// The Search key, on a field with something in it.
    ///
    /// **A typed ISBN is looked up, not searched for.** The search is filtered
    /// by language, and for an ISBN that means the one matching edition must be
    /// labelled with it. Plenty carry no language at all, so a book you own
    /// came back as nothing while its title found it.
    func search(onFound: @escaping (OpenLibraryClient.EditionChoice) -> Void) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let isbn = ISBN.fromTyped(trimmed) {
            lookUp(isbn: isbn, typedAs: trimmed, onFound: onFound)
            return
        }
        guard Self.isSearchable(trimmed) else {
            clear()
            needsMore = true
            return
        }
        run(trimmed)
    }

    /// Looks up one exact edition. `onFound` opens the edition picker; the book
    /// is also left as the one result, so Back from the picker lands on it.
    /// `typedAs` keeps your own text in the field; a scan fills in the ISBN.
    func lookUp(
        isbn: String,
        typedAs typed: String? = nil,
        onFound: @escaping (OpenLibraryClient.EditionChoice) -> Void
    ) {
        clear()
        query = typed ?? isbn
        lookupISBN = isbn
        searchedQuery = query
        isSearching = true

        searchTask = Task {
            do {
                let found = try await client.lookUp(isbn: isbn)
                guard !Task.isCancelled else { return }
                results = found.map { [$0] } ?? []
                if let found { onFound(found) }
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
            isSearching = false
            hasSearched = true
        }
    }

    private func run(_ trimmed: String) {
        searchTask?.cancel()
        lookupISBN = nil
        searchedQuery = trimmed
        needsMore = false
        errorMessage = nil
        isSearching = true

        searchTask = Task {
            let outcome: Result<[OpenLibraryClient.WorkResult], any Error>
            do {
                outcome = .success(try await client.search(trimmed, language: language))
            } catch {
                outcome = .failure(error)
            }
            // A cancelled search was replaced by a newer one, which owns every
            // field below — including `isSearching`, which a stale task
            // clearing would switch the spinner off mid-search.
            guard !Task.isCancelled else { return }
            isSearching = false

            switch outcome {
            case .success(let found):
                results = found.map { OpenLibraryClient.EditionChoice(work: $0) }
                hasSearched = true
            case .failure(OpenLibraryError.httpStatus(422)):
                // Open Library refusing the query, not failing: a lone very
                // common word ("the", "of") is rejected the same way a short
                // query is. So it's "keep typing", not "Search failed".
                results = []
                hasSearched = false
                needsMore = true
            case .failure(let error):
                results = []
                errorMessage = error.localizedDescription
                hasSearched = true
            }
        }
    }

    private func clear() {
        searchTask?.cancel()
        searchTask = nil
        results = []
        errorMessage = nil
        hasSearched = false
        isSearching = false
        searchedQuery = nil
        lookupISBN = nil
        needsMore = false
    }
}

/// Full-screen search, shown by the detached "+" button that `RootView`
/// declares as a search-role tab (`.prominent` on iOS 27). Per the spec the keyboard is up and the
/// field focused the instant it appears, so you can start typing without a tap.
///
/// It's the **content of a tab**, not a presented sheet, which means
/// **`@Environment(\.dismiss)` does nothing here** — there's nothing to dismiss.
/// Cancelling, and finishing an add, both call `onClose`, which switches the
/// selection back to whichever tab you came from.
struct SearchView: View {
    /// Returns to the previous tab. Called by Cancel.
    var onClose: () -> Void
    /// Returns to the previous tab *and* opens the new book's details.
    var onAdded: (UUID) -> Void

    @State private var model = BookSearchModel()
    /// Held here rather than left implicit so adding a book can pop the edition
    /// picker — the tab keeps this view alive, so an unmanaged stack would
    /// still be sitting on the picker the next time search opens.
    @State private var path: [OpenLibraryClient.EditionChoice] = []
    @State private var scanning = false
    /// Held until the camera sheet has gone: pushing the picker while a sheet
    /// is still sliding away is a presentation SwiftUI can drop.
    @State private var scannedISBN: String?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                searchField
                Divider()

                // The blank area below the field leaves search entirely — a tap
                // or a downward swipe there reads as "I'm done", not "just hide
                // the keyboard".
                //
                // It's a **layer behind** the results rather than a gesture on
                // the whole stack: a gesture wrapping the list would compete
                // with the rows' own taps, and one wrapping the field would
                // fight the text cursor.
                ZStack {
                    Color(.systemBackground)
                        .contentShape(.rect)
                        .onTapGesture { leave() }
                        .gesture(
                            // `onEnded`, not `onChanged`: closing the screen is
                            // too big an action to fire mid-drag off a stray
                            // downward drift. The width check keeps a sloppy
                            // horizontal swipe from counting.
                            DragGesture(minimumDistance: 20)
                                .onEnded { drag in
                                    let down = drag.translation.height
                                    if down > 40, abs(drag.translation.width) < down {
                                        leave()
                                    }
                                }
                        )

                    resultsList
                }
            }
            .navigationTitle("Add a Book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { cancel() }
                }
                ToolbarItem(placement: .topBarTrailing) { languageMenu }
            }
            .navigationDestination(for: OpenLibraryClient.EditionChoice.self) { choice in
                EditionPickerView(purpose: .add(choice.work, scanned: choice.scanned)) { bookID in
                    // Leave first, then tear down: popping the picker while
                    // it's still on screen would animate a pop the user sees
                    // on the way out.
                    onAdded(bookID)
                    path.removeAll()
                    model.reset()
                }
            }
        }
        .sheet(isPresented: $scanning, onDismiss: finishScan) {
            BarcodeScannerView { isbn in
                scannedISBN = isbn
                scanning = false
            }
        }
        // Opaque, edge to edge: as a plain layer nothing else paints behind us.
        .background(Color(.systemBackground).ignoresSafeArea())
        .task {
            // Only a blank field pulls the keyboard up. Coming back to a query
            // you already typed, you're returning to *read the results* — the
            // keyboard would cover them and have to be dismissed first.
            guard model.query.isEmpty else { return }

            // A beat after the fade — focusing mid-transition is unreliable and
            // the keyboard sometimes never comes up.
            try? await Task.sleep(for: .milliseconds(300))
            fieldFocused = true
        }
    }

    /// Cancel: abandons the search outright, so the next visit opens blank with
    /// the keyboard up rather than on a query you already walked away from.
    ///
    /// The opposite of `leave()` below, and the distinction is the point —
    /// Cancel is an explicit "forget this", where dismissing by tapping past
    /// the results is just stepping out.
    private func cancel() {
        fieldFocused = false
        model.reset()
        // Nothing can be pushed while this button is on screen — the edition
        // picker brings its own bar — but the stack is ours to own, so leave it
        // empty rather than assume.
        path.removeAll()
        onClose()
    }

    /// The keyboard's Search key. **Nothing typed means "I'm done"** — the same
    /// reading as a tap on the blank area below the field, and the same rule
    /// Library's field follows, so the key means one thing across the app.
    /// `leave()`, not `cancel()`: an empty field has nothing to forget.
    ///
    /// **With a query it runs the search** (since 2026-11-04 — it used to only
    /// drop the keyboard, when searching was as-you-type) and puts the keyboard
    /// away so the results can be read.
    ///
    /// A query Open Library won't take drops the keyboard too, under the "keep
    /// typing" note. Keeping it up was tried: submitting ends editing on its
    /// own and SwiftUI has no way to stop that, so asking for focus back made
    /// the keyboard visibly drop and spring up again — worse than a tap on the
    /// field to carry on.
    private func submit() {
        if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            leave()
            return
        }
        model.search { path = [$0] }
        fieldFocused = false
    }

    /// Runs however the camera closed. Backing out of it on a blank field puts
    /// the keyboard back, as this screen always opens.
    private func finishScan() {
        guard let isbn = scannedISBN else {
            if model.query.isEmpty { fieldFocused = true }
            return
        }
        scannedISBN = nil
        model.lookUp(isbn: isbn) { path = [$0] }
    }

    /// Leaves search. Drops focus first so returning starts from a clean state
    /// rather than an invisible field that still thinks it's first responder.
    ///
    /// Deliberately does **not** reset the query — leaving isn't finishing, and
    /// coming back to what you typed is the point. Cancel is the way to clear.
    private func leave() {
        fieldFocused = false
        onClose()
    }

    /// Which language you're searching in.
    ///
    /// **Labelled with the language, not just a globe.** A filter that silently
    /// drops most of the catalogue has to say so on the screen it's filtering —
    /// an icon alone would mean opening the menu to find out why a book isn't
    /// showing up. A `Picker` inside a `Menu` is the system's own list-with-a-
    /// checkmark, so there's nothing to draw by hand.
    private var languageMenu: some View {
        Menu {
            Picker("Language", selection: $model.language) {
                ForEach(SearchLanguage.menuOrder, id: \.self) { language in
                    Text(language.title).tag(language)
                }
            }
        } label: {
            Label(model.language.buttonTitle, systemImage: "globe")
                .labelStyle(.titleAndIcon)
        }
        .accessibilityLabel("Search language")
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Title, author, or ISBN", text: $model.query)
                .focused($fieldFocused)
                .textInputAutocapitalization(.never)
                // **✓ while empty, 🔍 once something's typed** (2026-11-04):
                // with nothing typed the key leaves search (see `submit`), and
                // ✓ says so where 🔍 promised a search. The owner asked for
                // `keyboard.chevron.compact.down`, but the key only comes in
                // fixed types and Done's ✓ is the nearest.
                .submitLabel(model.query.isEmpty ? .done : .search)
                // `.submitLabel` sets the key's type but **doesn't redraw a
                // keyboard that's already up** — typing a letter left the ✓ in
                // place. `reloadInputViews()`, sent to whatever is first
                // responder (this field), is what redraws it. Deferred a turn
                // so SwiftUI has handed the new type to the field first, and
                // only when emptiness flips, not on every keystroke.
                .onChange(of: model.query.isEmpty) {
                    Task { @MainActor in
                        UIApplication.shared.sendAction(
                            #selector(UIResponder.reloadInputViews),
                            to: nil, from: nil, for: nil
                        )
                    }
                }
                .onSubmit(submit)

            if !model.query.isEmpty {
                Button {
                    model.query = ""
                    fieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .accessibilityLabel("Clear search")
            }

            // Absent where there's no scanner (the simulator) rather than
            // disabled: nothing here offers a control that does nothing.
            if BarcodeScannerView.isSupported {
                Button {
                    fieldFocused = false
                    scanning = true
                } label: {
                    Image(systemName: "barcode.viewfinder")
                        .font(.title3)
                        // A bigger target without a taller field.
                        .padding(8)
                        .contentShape(.rect)
                        .padding(-8)
                }
                .accessibilityLabel("Scan a barcode")
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 10))
        .padding()
    }

    @ViewBuilder
    private var resultsList: some View {
        if let error = model.errorMessage {
            ContentUnavailableView {
                Label("Search failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            }
        } else if model.needsMore {
            ContentUnavailableView(
                "Keep typing",
                systemImage: "character.cursor.ibeam",
                description: Text("Open Library needs at least three letters, and more than a common word like \u{201C}the\u{201D} on its own.")
            )
        } else if model.results.isEmpty && model.isSearching {
            // The first search of a query, with nothing on screen yet. Open
            // Library takes seconds, and with the keyboard just put away a
            // blank screen for that long reads as nothing happening.
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.results.isEmpty && model.hasSearched && model.lookupISBN != nil {
            ContentUnavailableView(
                "Book not found",
                systemImage: "barcode.viewfinder",
                description: Text("Open Library has nothing under ISBN \(model.searchedQuery ?? model.query). Try searching for the title instead.")
            )
        } else if model.results.isEmpty && model.hasSearched {
            // The searched text, not the field's: you may have typed since.
            ContentUnavailableView.search(text: model.searchedQuery ?? model.query)
        } else if model.results.isEmpty {
            // Idle: the keyboard already fills the screen, so say nothing.
            Spacer()
        } else {
            List(model.results, id: \.work.id) { choice in
                NavigationLink(value: choice) {
                    SearchResultRow(work: choice.work)
                }
            }
            .listStyle(.plain)
            // The list covers the tap layer behind it, so dragging the results
            // is what dismisses the keyboard here. `.interactively` lets the
            // keyboard follow your finger and come back if you reverse.
            .scrollDismissesKeyboard(.interactively)
            .overlay(alignment: .top) {
                if model.isSearching {
                    ProgressView().padding(.top, 8)
                }
            }
        }
    }
}

private struct SearchResultRow: View {
    let work: OpenLibraryClient.WorkResult

    var body: some View {
        // `display…` throughout: with a language chosen these are the matching
        // edition's title and cover, so an English search shows "Crime and
        // Punishment" rather than the work's own Преступление и наказание.
        HStack(alignment: .top, spacing: 12) {
            BookCover(
                coverID: work.displayCoverID,
                title: work.displayTitle,
                authors: work.authorLine,
                width: 48
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(work.displayTitle)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Text(work.authorLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let year = work.firstPublishYear {
                        Text(String(year))
                    }
                    if work.displayEditionCount > 1 {
                        Text("·")
                        Text("\(work.displayEditionCount) editions")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }
}
