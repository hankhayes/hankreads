import Foundation
import WatchConnectivity

/// Sends the watch its list — see `WatchList`.
///
/// **Application context, not messages or file transfers.** A context is
/// "the latest state": each update replaces the last one undelivered, and the
/// watch picks it up whenever it next wakes, whether or not the phone is still
/// around. That's exactly the shape of a list that only ever needs to be
/// current, and it needs no entitlement, so a free personal team can sign it.
///
/// Fed from `HankReadsApp` whenever the snapshot's list changes. Every edit to
/// the library happens in this app, so "the watch is as fresh as the last time
/// the phone app ran" is the same as "the watch is current".
@MainActor
final class WatchSync: NSObject {
    /// The newest list, kept so it can be sent once the session is ready.
    private var latest: WatchList?

    /// What the watch was last given. Nil forces the next send — at launch, and
    /// after anything that might mean a different watch is listening.
    private var sent: WatchList?

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func publish(_ list: WatchList) {
        latest = list
        flush()
    }

    /// Sends `latest` if there's a watch app to send it to and it's news.
    ///
    /// Quietly does nothing until activation completes, and with no watch or no
    /// watch app installed — `updateApplicationContext` throws in both cases,
    /// and the delegate calls this again when either changes.
    private func flush() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated,
              session.isPaired, session.isWatchAppInstalled,
              let latest, latest != sent
        else { return }

        do {
            try session.updateApplicationContext(latest.applicationContext())
            sent = latest
        } catch {
            // The likeliest real failure is `payloadTooLarge` — see `WatchList`.
            // Nothing here can fix it, and the phone app shouldn't show anything
            // for a watch problem, so it's logged and the watch keeps its last list.
            print("WatchSync: couldn't update application context: \(error)")
        }
    }
}

// Delegate callbacks arrive on a WatchConnectivity queue, not the main thread,
// hence `nonisolated` and the hop back.
extension WatchSync: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        Task { @MainActor in self.flush() }
    }

    /// Installing the watch app, or pairing a watch, after the phone app is
    /// already running. Forgetting `sent` matters: the new install has nothing,
    /// whatever this object last sent.
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.sent = nil
            self.flush()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Switching to a different watch. Apple's contract is to reactivate, which
    /// connects the session to the newly active watch.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in
            self.sent = nil
            WCSession.default.activate()
        }
    }
}
