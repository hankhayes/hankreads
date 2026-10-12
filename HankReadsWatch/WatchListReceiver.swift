import Foundation
import Observation
import WatchConnectivity

/// Holds the list the phone last sent, and keeps it across launches.
///
/// **Saved to its own file, not just read from `receivedApplicationContext`.**
/// The session has to activate before that property means anything, so a list
/// read only from there would open on an empty state and fill in a moment
/// later. The file is read in `init`, before the first frame.
@MainActor
@Observable
final class WatchListReceiver: NSObject {
    /// Nil until the phone has sent anything at all — which the view says
    /// differently from a list that arrived empty.
    private(set) var list: WatchList?

    @ObservationIgnored
    private let file = URL.applicationSupportDirectory.appending(path: "watch-list.json")

    override init() {
        list = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(WatchList.self, from: $0) }
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    fileprivate func adopt(_ new: WatchList) {
        guard new != list else { return }
        list = new
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(new).write(to: file, options: .atomic)
        } catch {
            // Only costs the next cold launch its instant list; the session
            // redelivers the latest context anyway.
            print("WatchListReceiver: couldn't save list: \(error)")
        }
    }
}

// Callbacks arrive off the main thread. The context is decoded *before* the hop
// so only the Sendable `WatchList` crosses it, never `[String: Any]`.
extension WatchListReceiver: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        // Covers a context that arrived while the app wasn't running.
        guard let list = WatchList(applicationContext: session.receivedApplicationContext) else { return }
        Task { @MainActor in self.adopt(list) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let list = WatchList(applicationContext: applicationContext) else { return }
        Task { @MainActor in self.adopt(list) }
    }
}
