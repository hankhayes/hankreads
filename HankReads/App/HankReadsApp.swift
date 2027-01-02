import SwiftUI

@main
struct HankReadsApp: App {
    /// One store for the whole app, injected with `.environment` and read with
    /// `@Environment(LibraryStore.self)` — the `@Observable` pattern the rest of
    /// this family of apps uses.
    @State private var store = LibraryStore()

    /// Read-only access to the Obsidian vault, if one has been picked. Held
    /// here rather than per-view so the security-scoped bookmark is resolved
    /// once and every book's page sees the same grant.
    @State private var vault = ObsidianVault()

    /// Backup folder grant, held alongside the vault for the same reason: one
    /// resolved bookmark for the whole app.
    @State private var backup = LibraryBackup()

    /// The website's reading list, published from Settings on request. Held
    /// here so a publish still in flight when Settings closes reports back to
    /// the same object next time it opens.
    @State private var website = WebsitePublisher()

    /// Keeps the watch app's list current. Held for the app's lifetime because
    /// it's the WatchConnectivity session's delegate.
    @State private var watch = WatchSync()

    @AppStorage(Appearance.storageKey) private var appearance: Appearance = .auto

    @Environment(\.scenePhase) private var scenePhase

    /// Sizes the shared URL cache before anything can make a request.
    ///
    /// The default `diskCapacity` isn't a number Apple commits to and has
    /// historically been small enough to matter — a few hundred covers at
    /// 40–80 KB each would evict each other. This is the store that
    /// `CachedAsyncImage` relies on to show covers offline, so it's worth
    /// stating a size rather than hoping.
    ///
    /// It lives in `Library/Caches`: excluded from device backups, and the
    /// system is free to purge it under storage pressure. That's the right
    /// trade — every byte in it is re-downloadable.
    init() {
        URLCache.shared = URLCache(
            memoryCapacity: 16 * 1_024 * 1_024,
            diskCapacity: 100 * 1_024 * 1_024
        )
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(vault)
                .environment(backup)
                .environment(website)
                // Driven through the window rather than `.preferredColorScheme`
                // — see `Appearance.apply`. One place, and sheets come with it.
                //
                // Unanimated on launch: there's nothing to cross-fade *from*,
                // and the setting should simply already be true by first paint.
                .task { Appearance.apply(appearance, animated: false) }
                .onChange(of: appearance) { _, new in Appearance.apply(new) }
                // Off the snapshot rather than from inside `LibraryStore`, so the
                // store stays free of WatchConnectivity (and headless-testable).
                // Only fires when the *list* changes — reading a session doesn't
                // touch it — and `initial` sends it on launch.
                .onChange(of: store.snapshot.watchList, initial: true) { _, list in
                    watch.publish(list)
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                // Leaving the app, rather than on a nightly schedule. iOS won't
                // promise a background task runs on any particular night — it
                // skips days when the app goes unused — whereas this fires every
                // time you close it, so a backup is never more than one session
                // stale. `backUp` writes nothing when nothing has changed, so
                // most closes cost a hash and no file.
                //
                // `.background` and not `.inactive`: the latter also fires for
                // the app switcher and notification shade.
                Task { await backup.backUp(store.snapshot) }

            default:
                break
            }
        }
    }
}
