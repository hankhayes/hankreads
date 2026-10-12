import SwiftUI

/// The watch app: one scrolling list of unowned Want to Read books, A–Z by
/// author. Read-only — see `WatchList` for why the phone decides everything.
@main
struct HankReadsWatchApp: App {
    @State private var receiver = WatchListReceiver()

    var body: some Scene {
        WindowGroup {
            ToReadListView(list: receiver.list)
        }
    }
}
