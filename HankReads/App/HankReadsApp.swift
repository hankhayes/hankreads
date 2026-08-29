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

    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(vault)
        }
        .onChange(of: scenePhase) { _, phase in
            // Coming back to the app is the natural moment to pick up anything
            // added elsewhere and to flush writes queued while offline.
            if phase == .active {
                Task { await store.sync() }
            }
        }
    }
}
