import SwiftUI

/// Prompt shown when a book is marked finished. Both fields are optional — the
/// spec is explicit that finishing shouldn't be gated on writing a review, so
/// "Save" is always enabled.
struct FinishSessionSheet: View {
    let session: ReadingSession

    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var hasStart: Bool
    @State private var start: Date
    @State private var finish: Date
    @State private var rating: Double?
    @State private var review: String = ""

    init(session: ReadingSession) {
        self.session = session

        // An active session already carries a start; one created by "Already
        // read" has none, and the finish date it was just stamped with is today.
        let finished = session.finishDate ?? Date()
        _hasStart = State(initialValue: session.startDate != nil)
        // Clamped so the two pickers' ranges below can never be inverted —
        // an empty `start...finish` range traps at runtime.
        _start = State(initialValue: min(session.startDate ?? finished, finished))
        _finish = State(initialValue: finished)

        _rating = State(initialValue: session.rating)
        _review = State(initialValue: session.review ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ClearableDate(title: "Started", isSet: $hasStart) {
                        DatePicker(
                            "",
                            selection: $start,
                            in: ...finish,
                            displayedComponents: .date
                        )
                    }
                    // **No Clear on this one.** The whole sheet is "I finished
                    // this", `store.finish` takes a non-optional date, and a
                    // session with no finish date and no DNF flag *is* an active
                    // one — clearing it would save the book straight back onto
                    // Currently Reading.
                    DatePicker(
                        "Finished",
                        selection: $finish,
                        in: hasStart ? start... : Date.distantPast...,
                        displayedComponents: .date
                    )
                } header: {
                    Text("Dates")
                } footer: {
                    Text("Clear the start date if you don't remember when you began.")
                }

                Section("Rating") {
                    VStack(spacing: 10) {
                        StarRating(rating: $rating, interactive: true, size: 30, spacing: 8)
                        HStack {
                            Text(rating.map { "\($0.formatted()) of 5" } ?? "Not rated")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if rating != nil {
                                Button("Clear") { rating = nil }
                                    .font(.caption)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }

                Section("Review") {
                    TextEditor(text: $review)
                        .frame(minHeight: 120)
                }
            }
            // Setting a start again, after the finish date was moved back past
            // it while it was cleared, would otherwise leave the pair inverted.
            // The pickers' ranges can't catch that: both are *partial* ranges,
            // deliberately — a `start...finish` that inverts is an empty
            // `ClosedRange`, which traps at runtime.
            .onChange(of: hasStart) { _, isSet in
                if isSet { start = min(start, finish) }
            }
            .navigationTitle("Finished")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // A true cancel: nothing is written, so an in-progress book
                    // stays in progress and "Already read" doesn't log anything.
                    //
                    // This replaced a "Skip" button that *did* finish the book,
                    // only without a rating — which is what Save already does,
                    // since the rating is optional. Two buttons that both
                    // finished it, one looking like a way out, was the problem.
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(rating: rating, review: review)
                    }
                }
            }
        }
    }

    private func save(rating: Double?, review: String?) {
        store.finish(
            session,
            startDate: hasStart ? start : nil,
            finishDate: finish,
            rating: rating,
            review: review
        )
        dismiss()
    }
}

/// Prompt shown when a book is abandoned. Dates it today — there's no picker
/// here, unlike the finish sheet, because you're putting the book down as you
/// answer. The session editor can move the date afterwards.
///
/// Nothing is written until Save. This used to offer "Skip", which abandoned
/// the book anyway and only left the reason blank — the same trap
/// `FinishSessionSheet` had, where the button that looked like a way out was
/// really a second way to commit. Cancel is a true cancel: the book stays
/// exactly as it was, still being read.
struct AbandonSessionSheet: View {
    let session: ReadingSession

    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var reason: String = ""

    init(session: ReadingSession) {
        self.session = session
        _reason = State(initialValue: session.didNotFinishReason ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $reason)
                        .frame(minHeight: 120)
                } header: {
                    Text("Why did you stop?")
                } footer: {
                    Text("Optional. Today is recorded as the day you set the book aside.")
                }
            }
            .navigationTitle("Did Not Finish")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.abandon(session, reason: reason)
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Full editor for any session, current or past. The spec requires sessions be
/// editable and deletable at any time, so every field is reachable here —
/// including clearing the dates back to unknown.
struct SessionEditorSheet: View {
    let session: ReadingSession

    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var hasStart: Bool
    @State private var start: Date
    @State private var hasFinish: Bool
    @State private var finish: Date
    @State private var didNotFinish: Bool
    @State private var rating: Double?
    @State private var review: String
    @State private var reason: String
    @State private var confirmingDelete = false

    init(session: ReadingSession) {
        self.session = session
        _hasStart = State(initialValue: session.startDate != nil)
        _start = State(initialValue: session.startDate ?? Date())
        _hasFinish = State(initialValue: session.finishDate != nil)
        _finish = State(initialValue: session.finishDate ?? Date())
        _didNotFinish = State(initialValue: session.didNotFinish)
        _rating = State(initialValue: session.rating)
        _review = State(initialValue: session.review ?? "")
        _reason = State(initialValue: session.didNotFinishReason ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Dates") {
                    ClearableDate(title: "Started", isSet: $hasStart) {
                        DatePicker("", selection: $start, displayedComponents: .date)
                    }
                    // The end date is the same field either way, but it means
                    // something different depending on the toggle below, and
                    // "Finished" over a book you gave up on reads as a mistake.
                    ClearableDate(
                        title: didNotFinish ? "Set aside" : "Finished",
                        isSet: $hasFinish
                    ) {
                        DatePicker("", selection: $finish, displayedComponents: .date)
                    }
                }

                // No footer. It used to explain that an abandoned session keeps
                // no finish date, which stopped being true when DNF sessions
                // started carrying one.
                Section {
                    Toggle("Did not finish", isOn: $didNotFinish)
                }

                if !didNotFinish {
                    Section("Rating") {
                        VStack(spacing: 10) {
                            StarRating(rating: $rating, interactive: true, size: 28, spacing: 8)
                            if rating != nil {
                                Button("Clear rating") { rating = nil }.font(.caption)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }

                    Section("Review") {
                        TextEditor(text: $review).frame(minHeight: 100)
                    }
                } else {
                    Section("Why you stopped") {
                        TextEditor(text: $reason).frame(minHeight: 100)
                    }
                }

                Section {
                    Button(role: .destructive) {
                        confirmingDelete = true
                    } label: {
                        Text("Delete Session").frame(maxWidth: .infinity)
                    }
                } footer: {
                    Text("Removes this session and its rating and review. The book stays in your library.")
                }
            }
            .navigationTitle("Edit Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
        }
        // An `alert`, not a `confirmationDialog`, and attached to the
        // NavigationStack rather than the Form: a confirmation dialog anchors
        // itself to its presenting container, so raised from a Form row inside
        // a sheet it lands mid-screen instead of at the bottom edge. An alert
        // is centred no matter what presented it.
        .alert("Delete this session?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                store.delete(session)
                dismiss()
            }
            // `confirmationDialog` supplies Cancel automatically; an alert
            // does not.
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This can't be undone.")
        }
    }

    private func save() {
        var updated = session
        updated.startDate = hasStart ? start : nil
        updated.didNotFinish = didNotFinish
        // Kept for an abandoned session too — it's the day you set the book
        // down. What stops that reading as completed is `isFinished`, which
        // tests the flag alongside the date, not the date on its own.
        updated.finishDate = hasFinish ? finish : nil
        updated.rating = didNotFinish ? nil : rating
        updated.review = didNotFinish || review.isEmpty ? nil : review
        updated.didNotFinishReason = didNotFinish && !reason.isEmpty ? reason : nil

        store.update(updated)
        dismiss()
    }
}

/// Edits the book's own fields. `dateAdded` is editable per the spec; the rest
/// is here because Open Library's crowd-sourced data is sometimes wrong and
/// there's no reason to be stuck with it.
struct BookEditorSheet: View {
    let book: Book

    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var authors: String
    @State private var publisher: String
    @State private var publishedDate: String
    @State private var pageCount: String
    @State private var isbn: String
    @State private var blurb: String
    @State private var dateAdded: Date

    init(book: Book) {
        self.book = book
        _title = State(initialValue: book.title)
        _authors = State(initialValue: book.authors.joined(separator: ", "))
        _publisher = State(initialValue: book.publisher ?? "")
        _publishedDate = State(initialValue: book.publishedDate ?? "")
        _pageCount = State(initialValue: book.pageCount.map(String.init) ?? "")
        _isbn = State(initialValue: book.isbn ?? "")
        _blurb = State(initialValue: book.blurb ?? "")
        _dateAdded = State(initialValue: book.dateAdded)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Book") {
                    LabeledContent("Title") {
                        TextField("Title", text: $title).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Authors") {
                        TextField("Comma separated", text: $authors)
                            .multilineTextAlignment(.trailing)
                    }
                }

                Section("Edition") {
                    LabeledContent("Publisher") {
                        TextField("Publisher", text: $publisher).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Published") {
                        TextField("e.g. 2015", text: $publishedDate)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Pages") {
                        TextField("Pages", text: $pageCount)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("ISBN") {
                        TextField("ISBN", text: $isbn)
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                    }
                }

                Section("Added") {
                    DatePicker("Date added", selection: $dateAdded, displayedComponents: .date)
                }

                Section("About") {
                    TextEditor(text: $blurb).frame(minHeight: 120)
                }
            }
            // Every field on this sheet stays on its label's line — see
            // `OneLineLabeledContentStyle`. Applied to the Form rather than a
            // row so a field added later can't quietly get the old behaviour.
            .labeledContentStyle(.oneLine)
            .navigationTitle("Edit Book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(title.trimmed.isEmpty)
                }
            }
        }
    }

    private func save() {
        var updated = book
        updated.title = title.trimmed
        updated.authors = authors
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        updated.publisher = publisher.nilIfEmpty
        updated.publishedDate = publishedDate.nilIfEmpty
        updated.pageCount = Int(pageCount.trimmed)
        updated.isbn = isbn.nilIfEmpty
        updated.blurb = blurb.nilIfEmpty
        updated.dateAdded = dateAdded

        store.update(updated)
        dismiss()
    }
}

// MARK: - An optional date

/// One row: the date's name, a button that empties it, and the picker.
///
/// **This replaced a `Toggle` above a conditional `DatePicker`** (2026-08-31).
/// That shape cost two rows for one fact and made the picker appear and
/// disappear as the switch moved, so the section's height jumped every time.
/// The picker is always on screen now; clearing only **disables** it.
///
/// A disabled control can't be tapped, so the button has to be the way back as
/// well as the way out, and its glyph says which it currently is — **an ✕ when
/// there's a date, a + when there isn't.** One that always read "clear" would
/// have made the cleared state a dead end.
///
/// The date itself is *kept* while cleared rather than reset, so an accidental
/// Clear costs one tap to undo. What "cleared" means is entirely
/// `isSet` — the caller writes `isSet ? date : nil` and never reads the picker's
/// value otherwise.
///
/// Takes the picker as a builder rather than a date and a range: the two call
/// sites constrain it differently (`...finish` on one, unconstrained on the
/// other), and the ranges are `PartialRange`s of different types.
private struct ClearableDate<Picker: View>: View {
    let title: String
    @Binding var isSet: Bool
    @ViewBuilder let picker: Picker

    var body: some View {
        HStack {
            Text(title)
                // Greyed with the picker, so the whole row reads as off rather
                // than just the control on the end of it.
                .foregroundStyle(isSet ? .primary : .secondary)

            Spacer(minLength: 8)

            picker
                // The row's own `Text` is the label; the picker's would repeat
                // it and take the space this layout needs.
                .labelsHidden()
                .disabled(!isSet)

            Button {
                withAnimation(.snappy(duration: 0.2)) { isSet.toggle() }
            } label: {
                Image(systemName: isSet ? "xmark.circle.fill" : "plus.circle.fill")
                    .font(.title3)
                    // Grey to remove, accent to add: the ✕ is the same quiet
                    // affordance a text field's clear button uses, and adding a
                    // date is the action worth drawing the eye.
                    .foregroundStyle(isSet ? Color.secondary : Color.accentColor)
                    // Cross-fades the two glyphs instead of replacing the view.
                    .contentTransition(.symbolEffect(.replace))
            }
            // `.borderless`, or a Form row with a button in it makes the
            // *entire row* the button's tap target — including the picker.
            .buttonStyle(.borderless)
            .accessibilityLabel(isSet ? "Clear \(title) date" : "Set \(title) date")
        }
    }
}

// MARK: - Fields that don't wrap

/// Keeps a `LabeledContent` row on one line: label at the leading edge, content
/// filling whatever is left.
///
/// **`LabeledContent`'s default behaviour is to drop the content onto a second
/// line** once it stops fitting beside the label, and a `TextField`'s ideal
/// width is the full width of its text — so typing a long author name pushed the
/// whole value below "Authors" and you lost sight of what you were typing.
/// `AutomaticLabeledContentStyle` is the only style the iOS SDK ships, and it
/// has no knob for this; the layout has to be replaced.
///
/// An `HStack` can't wrap — it can only compress — so the field keeps its line
/// and **scrolls horizontally**, which is what a single-line `TextField` does on
/// its own once it's denied its ideal width. It's a `UITextField` underneath, so
/// it follows the caret.
///
/// Scoped to `BookEditorSheet`, not applied app-wide: Settings uses
/// `LabeledContent` for read-only values like the backup folder's name, where
/// wrapping to a second line is the *right* answer for something long.
private struct OneLineLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            // Fixed, so shrinking falls entirely on the content. Without this
            // the HStack compresses both and the label truncates to "Auth…"
            // to make room for text that was going to scroll anyway.
            configuration.label
                .fixedSize(horizontal: true, vertical: false)

            // Takes the rest of the row, which is both what stops the field
            // demanding its ideal width and what makes the whole right-hand
            // side of the row tappable.
            configuration.content
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

extension LabeledContentStyle where Self == OneLineLabeledContentStyle {
    fileprivate static var oneLine: OneLineLabeledContentStyle { .init() }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { trimmed.isEmpty ? nil : trimmed }
}
