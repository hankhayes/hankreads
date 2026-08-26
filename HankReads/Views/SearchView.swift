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

    private(set) var results: [OpenLibraryClient.WorkResult] = []
    private(set) var isSearching = false
    private(set) var errorMessage: String?
    private(set) var hasSearched = false

    private var searchTask: Task<Void, Never>?
    private let client = OpenLibraryClient()

    private func scheduleSearch() {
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
            // Let typing settle before hitting the network.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }

            isSearching = true
            defer { isSearching = false }

            do {
                let found = try await client.search(trimmed)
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
    /// Returns to the previous tab. Called by Cancel and after a book is added.
    var onClose: () -> Void

    @State private var model = BookSearchModel()
    @FocusState private var fieldFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                Divider()
                resultsList
            }
            .navigationTitle("Add a Book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { onClose() }
                }
            }
            .navigationDestination(for: OpenLibraryClient.WorkResult.self) { work in
                EditionPickerView(work: work) { onClose() }
            }
        }
        // Opaque, edge to edge: as a plain layer nothing else paints behind us.
        .background(Color(.systemBackground).ignoresSafeArea())
        .task {
            // A beat after the fade — focusing mid-transition is unreliable and
            // the keyboard sometimes never comes up.
            try? await Task.sleep(for: .milliseconds(300))
            fieldFocused = true
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Title, author, or ISBN", text: $model.query)
                .focused($fieldFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)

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
        HStack(alignment: .top, spacing: 12) {
            BookCover(
                coverID: work.coverID,
                title: work.title,
                authors: work.authorLine,
                width: 48
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(work.title)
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
                    if work.editionCount > 1 {
                        Text("·")
                        Text("\(work.editionCount) editions")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }
}
