import SwiftUI

/// Pick which edition of a book you actually own, from a wall of every cover
/// Open Library has for the work.
///
/// This is the reason the app is built on Open Library at all — it's the only
/// public book API that groups editions under a work, so "show me all the
/// covers" is a single request instead of guesswork.
struct EditionPickerView: View {
    /// Which of the two jobs this screen is doing.
    ///
    /// The wall is identical either way — same request, same filter, same
    /// fan-out, same arrangement — so the two share a view rather than a copy.
    /// What differs is only the header, the button at the bottom, and what
    /// happens when it's pressed.
    enum Purpose {
        /// From search: this work isn't on the shelf yet. `scanned` is the
        /// edition an ISBN named (scanned or typed), which opens first and selected.
        case add(OpenLibraryClient.WorkResult, scanned: OpenLibraryClient.Edition? = nil)
        /// From a book's ⋯ menu: swap the edition on a book already on it.
        case change(Book)
    }

    let purpose: Purpose
    /// Hands back the id of the book to open — the one just added, the one
    /// already on the shelf, or the one whose cover just changed.
    var onFinished: (UUID) -> Void

    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editions: [OpenLibraryClient.Edition] = []
    @State private var blurb: String?
    @State private var selection: OpenLibraryClient.Edition?
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var confirmingSecondEdition = false
    /// Set the moment a tile is tapped, so the arriving fan-out can select the
    /// book's current edition **only** while the choice is still ours to make.
    @State private var userPicked = false

    /// How many editions the work has on Open Library, against how many
    /// records we've read. The gap is what "Load more" is for.
    @State private var total = 0
    /// Records consumed, **not** editions kept — the print-on-demand filter
    /// throws most of them away, and paging by survivors would re-read the rest
    /// forever. This is the next request's offset.
    @State private var scanned = 0
    @State private var isLoadingMore = false
    /// Kept apart from `loadError`, which replaces the grid. A page that fails
    /// to arrive must leave the covers you already have alone.
    @State private var moreError: String?

    /// Read-only here: search owns this preference, this screen obeys it.
    @AppStorage(SearchLanguage.storageKey) private var language: SearchLanguage = .default
    /// An escape hatch, not a setting — it lasts as long as this screen does.
    @State private var showingEveryLanguage = false

    private let client = OpenLibraryClient()
    private let columns = [GridItem(.adaptive(minimum: 92), spacing: 16)]

    // MARK: What the purpose decides

    /// **Optional, and not force-unwrapped.** A book added through the picker's
    /// load-error path has no work key, and neither does one restored from an
    /// old backup — there's nothing to show editions of. The ⋯ menu hides the
    /// option in that case, and `load` reports it if we get here anyway.
    private var workKey: String? {
        switch purpose {
        case .add(let work, _):  work.key
        case .change(let book): book.workKey
        }
    }

    private var titleLine: String {
        switch purpose {
        case .add(let work, _): work.displayTitle
        case .change(let book): book.title
        }
    }

    private var authorLine: String {
        switch purpose {
        case .add(let work, _): work.authorLine
        case .change(let book): book.authorLine
        }
    }

    private var isChangingCover: Bool {
        if case .change = purpose { return true }
        return false
    }

    private var scannedEdition: OpenLibraryClient.Edition? {
        if case .add(_, let scanned) = purpose { return scanned }
        return nil
    }

    /// The edition this book is already on, if it's turned up in the wall yet.
    private var currentEdition: OpenLibraryClient.Edition? {
        guard case .change(let book) = purpose else { return nil }
        return editions.first {
            if let key = book.editionKey, $0.key == key { return true }
            if let isbn = book.isbn, $0.isbn == isbn { return true }
            return false
        }
    }

    /// The covers actually on the wall.
    ///
    /// **Filtered, unlike the sort that put them in this order** — the whole
    /// point of choosing a language is not scrolling past a thousand editions
    /// you can't read. Two deliberate softenings:
    ///
    /// - An empty result falls back to showing everything. We only fetch the
    ///   first 50 of what can be 1,179 edition records, so a work that passed
    ///   the search filter can still have nothing matching in the batch we got.
    ///   A wall of foreign covers beats an empty screen and no way forward.
    /// - `showingEveryLanguage` exists because the filter can also be wrong in
    ///   the other direction: the edition you own may simply have no language
    ///   recorded under a preference that isn't English.
    ///
    /// **A scanned edition always leads, whatever the filters say.** It's the
    /// book in your hand, so its language, a missing cover or a print-on-demand
    /// publisher is no reason to hide it. It's placed here rather than merged
    /// into `editions`, where the fan-out's arrangement would move a coverless
    /// one down the wall.
    private var visibleEditions: [OpenLibraryClient.Edition] {
        guard let scannedEdition else { return filteredEditions }
        return [scannedEdition] + filteredEditions.filter { $0.key != scannedEdition.key }
    }

    private var filteredEditions: [OpenLibraryClient.Edition] {
        if showingEveryLanguage { return editions }
        let matching = editions.filter { language.includes($0.language) }
        return matching.isEmpty ? editions : matching
    }

    /// How many covers the filter is keeping off screen. Zero means there's
    /// nothing to offer to unhide, so the button doesn't appear.
    private var hiddenCount: Int {
        editions.filter {
            !language.includes($0.language) && $0.key != scannedEdition?.key
        }.count
    }

    /// Set when the selected edition is already on the shelf — the case where
    /// adding would leave two copies of the same thing.
    ///
    /// **Only ever consulted while adding.** Changing a book's own cover can't
    /// duplicate anything: there's one book either way.
    private var owned: Book? {
        guard !isChangingCover else { return nil }
        return store.snapshot.ownedEdition(key: selection?.key, isbn: selection?.isbn)
    }

    /// Other editions of this work you already have. Only consulted when
    /// `owned` is nil, so it never counts the selected edition against itself.
    private var otherOwnedEditions: [Book] {
        guard !isChangingCover, let workKey else { return [] }
        return store.snapshot.books(inWork: workKey)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if isLoading {
                    ProgressView("Finding editions…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else if let loadError {
                    // A failed edition lookup must not block adding the book —
                    // we can still save it from the search result alone.
                    VStack(spacing: 8) {
                        Text("Couldn't load editions")
                            .font(.subheadline.weight(.medium))
                        Text(loadError)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                } else {
                    grid
                    loadMore
                }
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom) { addBar }
        .navigationTitle(isChangingCover ? "Change Cover" : "Choose an Edition")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Only when changing: the add flow is *pushed* onto search's stack
            // and already has a back button, where this is presented as a sheet
            // and would otherwise have no way out.
            if isChangingCover {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task { await load() }
        // Hiding the other languages again can hide what you'd selected, which
        // would leave the Add bar describing an edition with no tile on screen.
        .onChange(of: showingEveryLanguage) {
            if let selection, !visibleEditions.contains(selection) {
                self.selection = visibleEditions.first
            }
        }
        // Cancelling just dismisses, which leaves you on the grid with your
        // selection intact — the way back to picking a different edition.
        .alert("Already in your library", isPresented: $confirmingSecondEdition) {
            Button("Cancel", role: .cancel) { }
            Button("Add Anyway") { add() }
        } message: {
            Text("You already have a different edition of \(titleLine). Adding this one keeps both, tracked separately.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Adding: the title from the language you searched in, the same one
            // the row you tapped was showing. Changing: the book's own title,
            // which may be one you've edited — this screen doesn't touch it.
            Text(titleLine)
                .font(.title2.weight(.semibold))
            Text(authorLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !editions.isEmpty { editionCount }
        }
    }

    /// Says what you're looking at, and offers the way out of it. Without the
    /// count naming the language, a filtered wall just looks like a work with
    /// fewer editions than the search row promised.
    @ViewBuilder
    private var editionCount: some View {
        HStack(spacing: 6) {
            Text(countLine)
                .foregroundStyle(.tertiary)

            if hiddenCount > 0 {
                Button(showingEveryLanguage ? "Show \(language.title) only" : "Show all") {
                    withAnimation(.snappy(duration: 0.2)) {
                        showingEveryLanguage.toggle()
                    }
                }
                .buttonStyle(.borderless)
            }
        }
        .font(.caption)
    }

    private var countLine: String {
        let count = visibleEditions.count
        guard !showingEveryLanguage, hiddenCount > 0 else { return "\(count) editions" }
        return "\(count) \(language.title) editions"
    }

    private var grid: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
            ForEach(visibleEditions) { edition in
                Button {
                    selection = edition
                    userPicked = true
                } label: {
                    EditionTile(
                        edition: edition,
                        isSelected: selection?.id == edition.id
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// The tail of the fetch, which is normally just a progress line.
    ///
    /// **Everything loads on its own**, so this is a spinner while the fan-out
    /// is in flight and a retry only if a batch didn't arrive. It disappears
    /// the moment the whole catalogue is in, which for most books is
    /// immediately — Demon Copperhead's eleven editions come whole in the first
    /// request and this never draws at all.
    @ViewBuilder
    private var loadMore: some View {
        if scanned < total {
            VStack(spacing: 6) {
                if isLoadingMore {
                    ProgressView()
                    Text("Loading \((total - scanned).formatted()) more editions…")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    Button("Load the rest") {
                        Task { await fetchTheRest() }
                    }
                    .buttonStyle(.bordered)

                    Text(moreError ?? "\((total - scanned).formatted()) more on Open Library")
                        .font(.caption)
                        .foregroundStyle(moreError == nil ? .tertiary : .secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        }
    }

    /// Pinned above the home indicator so committing never requires scrolling
    /// back.
    ///
    /// While adding, the button has two jobs, because the edition you tapped may
    /// be one you already own: adding a duplicate of the *same* edition is never
    /// what anyone means, so that case turns into a way to go read it instead.
    private var addBar: some View {
        VStack(spacing: 8) {
            caption

            Button {
                if isChangingCover {
                    changeCover()
                } else if let owned {
                    onFinished(owned.id)
                } else if !otherOwnedEditions.isEmpty {
                    // A second edition is allowed, just rarely intended —
                    // confirm rather than block.
                    confirmingSecondEdition = true
                } else {
                    add()
                }
            } label: {
                Text(buttonTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            // While changing, the current edition is the one selected when the
            // screen opens; there's nothing to commit until you pick another.
            .disabled(isLoading || (isChangingCover && isOnCurrentEdition))
        }
        .padding()
        .background(.bar)
    }

    private var isOnCurrentEdition: Bool {
        selection != nil && selection == currentEdition
    }

    private var buttonTitle: String {
        guard isChangingCover else { return owned == nil ? "Add to Library" : "View in Library" }
        return isOnCurrentEdition ? "Current Edition" : "Use This Edition"
    }

    @ViewBuilder
    private var caption: some View {
        if owned != nil {
            Label("This edition is already on your shelf", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let selection {
            Text(selection.subtitle.isEmpty ? "Selected edition" : selection.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    /// Two phases on purpose: a small page paints the wall, then everything
    /// else arrives behind it.
    ///
    /// The first request is 200 records so there's something to look at in
    /// about a second. `fetchTheRest` then takes the entire catalogue in one
    /// fan-out, which for a work like Pride and Prejudice is 4,041 records and
    /// costs one round trip. Waiting for all of it before drawing anything
    /// would mean three seconds of spinner on exactly the books that most need
    /// a good cover wall.
    private func load() async {
        isLoading = true
        // Before the request, so a wall that fails to load still adds the
        // edition you scanned.
        selection = scannedEdition

        guard let workKey else {
            // Only reachable if the ⋯ menu offered this for a book with no work
            // key, which it doesn't — say so rather than spin forever.
            loadError = "This book isn't linked to an Open Library work, so there are no other editions to show."
            isLoading = false
            return
        }

        // Editions and blurb are independent — fetch them together rather than
        // making the user wait for one then the other. The blurb is only wanted
        // when adding: changing a cover must not overwrite one you've edited.
        async let editionsTask = client.editions(workKey: workKey, language: language)
        async let blurbTask: String? = isChangingCover
            ? nil
            : (try? await client.blurb(workKey: workKey))

        do {
            let page = try await editionsTask
            editions = page.editions
            total = page.total
            scanned = page.scanned
            // Changing: start on the edition the book is already using, so the
            // wall opens showing you where you are. Adding, or if that edition
            // hasn't turned up yet: the first entry, which sorts as the
            // best-looking edition in your language that has a cover.
            // A scanned edition leads the wall, so it's the first entry too.
            selection = currentEdition ?? visibleEditions.first
        } catch {
            loadError = error.localizedDescription
        }

        // A missing blurb is normal (~10% of books) and never an error.
        blurb = await blurbTask

        // The wall is up; everything else lands behind it.
        isLoading = false
        await fetchTheRest()
    }

    /// Takes every remaining edition in one fan-out, and merges it in.
    ///
    /// Runs automatically once the first page is drawn, and again if the button
    /// is pressed — which only happens when a page failed the first time, since
    /// a clean run leaves nothing to fetch.
    private func fetchTheRest() async {
        guard scanned < total, !isLoadingMore, let workKey else { return }
        isLoadingMore = true
        moreError = nil
        defer { isLoadingMore = false }

        let rest = await client.remainingEditions(
            workKey: workKey,
            language: language,
            from: scanned,
            total: total
        )
        scanned = rest.scanned
        merge(rest.editions)

        if rest.failures > 0 {
            moreError = rest.failures == 1
                ? "One batch didn't load. Tap to try again."
                : "\(rest.failures) batches didn't load. Tap to try again."
        }
    }

    /// Folds new editions into the wall **without disturbing it** — see
    /// `appending(_:to:language:)`. Covers that arrive with the fan-out land
    /// after the covers already drawn rather than among them, so nothing you're
    /// looking at moves.
    ///
    /// The selection is deliberately left alone unless there wasn't one. It may
    /// be something you tapped, and it shouldn't move just because more of the
    /// catalogue turned up.
    private func merge(_ incoming: [OpenLibraryClient.Edition]) {
        // Keyed dedupe: the server pages a live catalogue, so a record can in
        // principle shift across a page boundary between requests and arrive
        // twice. `ForEach` over duplicate ids is a broken grid. It also makes
        // retrying a failed fan-out safe, since that re-reads pages we have.
        var seen = Set(editions.map(\.key))
        let fresh = incoming.filter { seen.insert($0.key).inserted }
        guard !fresh.isEmpty else { return }

        editions = OpenLibraryClient.appending(fresh, to: editions, language: language)

        // The book's own edition may only turn up with the fan-out — it's one
        // record among up to 4,041, and the first page holds 200. Select it when
        // it lands, but never over a tile you've already tapped.
        if !userPicked, let currentEdition { selection = currentEdition }
        if selection == nil { selection = visibleEditions.first }
    }

    private func add() {
        guard case .add(let work, _) = purpose else { return }
        let book = OpenLibraryClient.makeBook(
            work: work,
            edition: selection,
            blurb: blurb
        )
        store.add(book)
        onFinished(book.id)
    }

    /// Points an existing book at a different edition. What carries over and
    /// what doesn't is decided in `changingEdition(of:to:)`, next to `makeBook`.
    private func changeCover() {
        guard case .change(let book) = purpose, let edition = selection else { return }
        let updated = OpenLibraryClient.changingEdition(of: book, to: edition)
        store.update(updated)
        onFinished(updated.id)
    }
}

private struct EditionTile: View {
    let edition: OpenLibraryClient.Edition
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BookCover(
                coverID: edition.coverID,
                title: edition.title,
                authors: "",
                width: 92
            )
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white, Color.accentColor)
                        .padding(4)
                }
            }

            Text(edition.publisher ?? "Unknown publisher")
                .font(.caption2.weight(.medium))
                .lineLimit(1)
            Text(edition.publishYear.map(String.init) ?? "—")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(width: 92, alignment: .leading)
    }
}
