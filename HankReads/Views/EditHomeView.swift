import SwiftUI
import UIKit

/// Choose which shelves Home shows, and drag them into the order you want.
///
/// **The tick is not a selection, and that's the point.** `List` will draw a
/// circular tick for free — give it a `selection:` binding in edit mode and
/// every row gets one — but what it draws is a *selected item*: the row turns
/// grey to say so, and dragging one selected row drags every other selected row
/// with it. Right for "move these three into a folder", wrong for this, where
/// the tick means "show this shelf on Home" and each shelf moves on its own. So
/// the tick is an ordinary `Button` and there is no selection anywhere.
///
/// **The list itself is a real `UITableView`** — see `ShelfOrderTable`.
struct EditHomeView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// The same key `HomeView` reads, so a tick or a drag lands on Home
    /// immediately — dismissing this sheet reveals a screen that has already
    /// changed, rather than one that changes as you watch.
    @AppStorage(HomeLayout.storageKey) private var layout: HomeLayout = .default

    private static let footer = """
        Tap a circle to show or hide a shelf, and drag the handle to reorder. \
        A shelf with no books in it stays hidden either way.
        """

    var body: some View {
        NavigationStack {
            ShelfOrderTable(
                order: layout.order,
                counts: counts,
                footer: Self.footer,
                reorder: { layout.reorder($0) }
            )
            // The table paints its own grouped background, but only inside its
            // frame; without this the strip under it is the sheet's white.
            .background(Color(.systemGroupedBackground))
            // Bottom only. The table adds its own inset for the home indicator,
            // so ignoring the top as well would just risk row one sliding under
            // the navigation bar for no gain — four rows never scroll.
            .ignoresSafeArea(.container, edges: .bottom)
            .navigationTitle("Edit Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// Read once here rather than per row: the library can't change while this
    /// sheet is up, and `books(on:)` walks every book.
    private var counts: [Shelf: Int] {
        Dictionary(
            uniqueKeysWithValues: Shelf.allCases.map {
                ($0, store.snapshot.books(on: $0).count)
            }
        )
    }
}

// MARK: - The table

/// A `UITableView` in editing mode, wrapped for SwiftUI.
///
/// **This is the one screen in the app that isn't SwiftUI, and the reason is
/// the drag.** A SwiftUI `List` with `.onMove` reorders natively, but it puts a
/// press-and-hold in front of the lift and offers no way to shorten it —
/// `onMove(perform:)` is the whole public surface, with nothing on `List` for
/// cadence or hold duration. Mail feels quicker because Mail is a
/// `UITableView`: its **reorder control starts the move on touch-down**, no
/// press duration at all. That's what this is here for, and it's the only thing
/// it buys — the row content is still SwiftUI, hosted per cell.
///
/// Three settings keep it that way, and all three matter:
/// - **`allowsSelectionDuringEditing = false`** — editing a table normally means
///   selecting rows in it. Rows here are never selected, so nothing goes grey.
/// - **`editingStyleForRowAt` = `.none`** — otherwise every row gets a red
///   delete circle at its leading edge, where our tick lives.
/// - **`dragInteractionEnabled = false`** — with a drag delegate set, UIKit
///   routes reordering through drag-and-drop, which brings back the long press
///   this whole file exists to avoid. There's no drag delegate here; turning the
///   interaction off as well makes that a decision rather than an omission.
private struct ShelfOrderTable: UIViewControllerRepresentable {
    let order: [Shelf]
    let counts: [Shelf: Int]
    let footer: String
    let reorder: ([Shelf]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> ShelfOrderController {
        ShelfOrderController(coordinator: context.coordinator)
    }

    func updateUIViewController(_ controller: ShelfOrderController, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(order: order, counts: counts)
    }

    @MainActor
    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
        var parent: ShelfOrderTable
        weak var tableView: UITableView?

        /// The coordinator's own copy, and the table's source of truth.
        ///
        /// **It's deliberately updated inside `moveRowAt` before SwiftUI hears
        /// about the drag.** UIKit has already animated the row into place by
        /// then; when the new layout comes back round through
        /// `updateUIViewController`, this matches it, `apply` sees no change and
        /// doesn't reload. Reloading there would replace UIKit's animation with
        /// a hard cut at the end of every drag.
        private var order: [Shelf]
        private var counts: [Shelf: Int]

        init(_ parent: ShelfOrderTable) {
            self.parent = parent
            self.order = parent.order
            self.counts = parent.counts
        }

        func apply(order newOrder: [Shelf], counts newCounts: [Shelf: Int]) {
            let orderChanged = newOrder != order
            let countsChanged = newCounts != counts
            order = newOrder
            counts = newCounts

            guard let tableView, orderChanged || countsChanged else { return }
            if orderChanged {
                tableView.reloadData()
            } else {
                // `reconfigure`, not `reload`: it keeps each cell, so the
                // reorder control doesn't blink.
                tableView.reconfigureRows(at: tableView.indexPathsForVisibleRows ?? [])
            }
        }

        // MARK: Data source

        func numberOfSections(in tableView: UITableView) -> Int { 1 }

        func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
            order.count
        }

        func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
            parent.footer
        }

        func tableView(
            _ tableView: UITableView,
            cellForRowAt indexPath: IndexPath
        ) -> UITableViewCell {
            let cell = tableView.dequeueReusableCell(
                withIdentifier: ShelfOrderController.cellID,
                for: indexPath
            )
            let shelf = order[indexPath.row]

            // `UIHostingConfiguration` puts a SwiftUI view inside a UIKit cell,
            // which is what keeps this swap to the list mechanism alone — the
            // row is the same code it was, self-sizing included.
            cell.contentConfiguration = UIHostingConfiguration {
                ShelfRowContent(shelf: shelf, count: counts[shelf] ?? 0)
            }
            // The three-line grabber. It appears only while the table is
            // editing and `canMoveRowAt` says yes.
            cell.showsReorderControl = true
            return cell
        }

        /// Every row, whether the shelf is shown or hidden — visibility and
        /// position are unrelated, and a hidden shelf still has a place to sit.
        func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
            true
        }

        func tableView(
            _ tableView: UITableView,
            moveRowAt source: IndexPath,
            to destination: IndexPath
        ) {
            guard source != destination else { return }
            var moved = order
            moved.insert(moved.remove(at: source.row), at: destination.row)
            order = moved
            parent.reorder(moved)
        }

        // MARK: Delegate

        func tableView(
            _ tableView: UITableView,
            editingStyleForRowAt indexPath: IndexPath
        ) -> UITableViewCell.EditingStyle {
            .none
        }

        func tableView(
            _ tableView: UITableView,
            shouldIndentWhileEditingRowAt indexPath: IndexPath
        ) -> Bool {
            false
        }
    }
}

/// Hosts the table. A plain `UIViewController` rather than a
/// `UITableViewController`, which would want to own the navigation item that
/// the SwiftUI `NavigationStack` outside it already owns.
private final class ShelfOrderController: UIViewController {
    static let cellID = "shelf"

    private let coordinator: ShelfOrderTable.Coordinator
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    init(coordinator: ShelfOrderTable.Coordinator) {
        self.coordinator = coordinator
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not loaded from a storyboard")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        // Pinned to the view rather than its safe area, so the table's own
        // content inset handles the home indicator — scrolling under it is the
        // native behaviour.
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellID)
        tableView.dataSource = coordinator
        tableView.delegate = coordinator
        coordinator.tableView = tableView

        // See the type comment: no selection, and no drag-and-drop path.
        tableView.allowsSelection = false
        tableView.allowsSelectionDuringEditing = false
        tableView.dragInteractionEnabled = false

        // Editing from the moment it opens, unanimated — there's no "Edit"
        // button to press first, so there's no transition to show.
        tableView.setEditing(true, animated: false)
    }
}

// MARK: - The row

/// One row's content: the tick, the shelf, and how many books are on it.
///
/// **Holds its own `@AppStorage` rather than being handed the state.** The
/// hosting configuration is built when a cell is configured, so a tick that
/// reported upward would need the cell reconfigured to redraw. Reading the
/// preference here instead means SwiftUI updates the row in place, and the
/// table never hears about visibility at all — it only owns the order.
private struct ShelfRowContent: View {
    let shelf: Shelf
    let count: Int

    @AppStorage(HomeLayout.storageKey) private var layout: HomeLayout = .default

    private var isVisible: Bool { layout.isVisible(shelf) }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                // Animated so the symbol swaps rather than snaps. The change
                // itself is instant — it's already on Home behind this sheet.
                withAnimation(.snappy(duration: 0.2)) { layout.toggle(shelf) }
            } label: {
                Image(systemName: isVisible ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isVisible ? Color.accentColor : Color.secondary)
                    // Cross-fades the two glyphs instead of replacing the view.
                    .contentTransition(.symbolEffect(.replace))
            }
            // `.plain`, or the button borrows the row's full width and the
            // whole row flashes on a tap.
            .buttonStyle(.plain)
            .accessibilityLabel(isVisible ? "Hide \(shelf.title)" : "Show \(shelf.title)")

            Text(shelf.title)

            Spacer()

            // The count says why a ticked shelf might still be missing from
            // Home, which is otherwise the confusing case.
            Text("\(count)")
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
    }
}
