import SwiftUI
import UIKit

/// The little square that flashes "Started Reading" and fades away.
///
/// ## There is no system component for this
///
/// The box this imitates — volume, AirPods connecting, Music's "Added to
/// Library" — is Apple's own and has never been public API. Checked against the
/// iOS 26.2 SDK before building: SwiftUI has **nothing** named Toast, HUD,
/// Banner, Transient, Ephemeral or Notification, and TipKit's `TipView` is a
/// different thing (feature discovery, dismissed by hand, persisted as seen).
///
/// **What *is* public is the material**, which is the part worth having.
/// `.glassEffect(_:in:)` and `Glass` are real API in iOS 26, so this is the
/// genuine Liquid Glass the system uses rather than a `.ultraThinMaterial`
/// impression of it.
struct StatusHUD: View {
    let announcement: StatusAnnouncement

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: announcement.symbol)
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
                // Draws attention to the glyph without moving the box.
                .symbolEffect(.bounce, value: announcement.id)

            Text(announcement.text)
                .font(.callout.weight(.medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .frame(width: 148, height: 148)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        // One element, so VoiceOver doesn't read the symbol separately. It's
        // also announced outright below, since a view this short-lived isn't
        // reliably reached by a swipe.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(announcement.text)
    }
}

extension View {
    /// Flashes the store's latest status change over this view, then clears it.
    ///
    /// Applied once, at the root, rather than per screen: the announcement is
    /// raised by the store, so it can arrive while any tab is on screen — and a
    /// sheet dismissing itself as it fires must not take the HUD with it.
    func statusHUD(from store: LibraryStore) -> some View {
        modifier(StatusHUDOverlay(store: store))
    }
}

private struct StatusHUDOverlay: ViewModifier {
    let store: LibraryStore

    /// How long it stays up. Long enough to read two words, short enough that
    /// it's gone before it's in the way.
    private static let duration = Duration.milliseconds(1400)

    func body(content: Content) -> some View {
        content
            .overlay {
                if let announcement = store.announcement {
                    StatusHUD(announcement: announcement)
                        // Scales from slightly small so it reads as arriving
                        // rather than blinking on.
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            // Nothing here is tappable, and the HUD must never swallow a tap
            // meant for the button that raised it.
            .allowsHitTesting(true)
            .animation(.snappy(duration: 0.28), value: store.announcement?.id)
            // Keyed on the id, so doing the same thing twice re-runs this and
            // shows the second one.
            .task(id: store.announcement?.id) {
                guard let announcement = store.announcement else { return }
                // Said out loud, because a HUD that leaves in 1.4s can't be
                // found by swiping to it.
                UIAccessibility.post(notification: .announcement, argument: announcement.text)

                try? await Task.sleep(for: Self.duration)
                guard !Task.isCancelled else { return }
                store.clearAnnouncement()
            }
    }
}
