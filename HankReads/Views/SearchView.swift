import SwiftUI
import Observation

/// Debounced Open Library search.
///
/// The debounce matters: without it every keystroke fires a request, and
/// out-of-order responses make results flicker between queries. Each new query
/// cancels the previous task outright, so only the latest one can ever land.
@MainActor
@Observable
final class BookSearchModel {
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            scheduleSearch()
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
            // No debounce: a menu pick is one deliberate act, not typing.
            scheduleSearch(debounced: false)
        }
    }

    init() {
        // Unset must mean English, not "any" — `?? ""` would decode to `.any`
        // and quietly turn the filter off on a fresh install.
        language = UserDefaults.standard.string(forKey: SearchLanguage.storageKey)
            .flatMap(SearchLanguage.init(rawValue:)) ?? .default
    }

    private(set) var results: [OpenLibraryClient.WorkResult] = []
    private(set) var isSearching = false
    private(set) var errorMessage: String?
    private(set) var hasSearched = false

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
        searchTask?.cancel()
        searchTask = nil
        query = ""
        results = []
        errorMessage = nil
        hasSearched = false
        isSearching = false
    }

    private func scheduleSearch(debounced: Bool = true) {
        searchTask?.cancel()

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            errorMessage = nil
            hasSearched = false
            isSearching = false
            return
        }

        searchTask = Task {
            if debounced {
                // Let typing settle before hitting the network.
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
            }

            isSearching = true
            defer { isSearching = false }

            do {
                let found = try await client.search(trimmed, language: language)
                guard !Task.isCancelled else { return }
                results = found
                errorMessage = nil
                hasSearched = true
            } catch {
                guard !Task.isCancelled else { return }
                results = []
                errorMessage = error.localizedDescription
                hasSearched = true
            }
        }
    }
}

/// Full-screen search, shown by the detached "+" button that `RootView`
/// declares as a `role: .search` tab. Per the spec the keyboard is up and the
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
    @State private var path: [OpenLibraryClient.WorkResult] = []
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
            .navigationDestination(for: OpenLibraryClient.WorkResult.self) { work in
                EditionPickerView(purpose: .add(work)) { bookID in
                    // Leave first, then tear down: popping the picker while
                    // it's still on screen would animate a pop the user sees
                    // on the way out.
                    onAdded(bookID)
                    path.removeAll()
                    model.reset()
                }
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
    ///
    /// With a query it only drops the keyboard. There's nothing to submit —
    /// searching is as-you-type — and the results underneath are the reason
    /// you're here, so leaving would throw away what you asked for.
    ///
    /// `leave()`, not `cancel()`: an empty field has nothing to forget.
    private func submit() {
        if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            leave()
        } else {
            fieldFocused = false
        }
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
                .submitLabel(.search)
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
        } else if model.results.isEmpty && model.hasSearched && !model.isSearching {
            ContentUnavailableView.search(text: model.query)
        } else if model.results.isEmpty {
            // Idle: the keyboard already fills the screen, so say nothing.
            Spacer()
        } else {
            List(model.results) { work in
                NavigationLink(value: work) {
                    SearchResultRow(work: work)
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
