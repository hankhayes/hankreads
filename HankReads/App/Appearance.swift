import SwiftUI
import UIKit

/// Light, dark, or follow the phone.
///
/// Lives under `HankReads/App/` rather than `Shared/` because `ColorScheme` is
/// SwiftUI and `Shared/` is deliberately Foundation-only.
///
/// **The raw values are persisted**, so they're spelled out rather than left to
/// the compiler's defaults and must not be renamed casually — a changed string
/// reads as an unknown value and silently drops the owner back to `.auto`.
enum Appearance: String, CaseIterable, Identifiable {
    case light
    case dark
    /// Whatever the system is doing, including a scheduled switch at sunset.
    case auto

    var id: Self { self }

    var label: String {
        switch self {
        case .light: "Light"
        case .dark:  "Dark"
        case .auto:  "Auto"
        }
    }

    /// **`.unspecified` is the point of using UIKit here.** It means "inherit
    /// from the system", which is a live relationship — the window follows the
    /// phone from then on, including a switch at sunset.
    ///
    /// SwiftUI's `.preferredColorScheme(nil)` cannot express that. Nil there
    /// means "state no preference", so a view already on screen simply keeps
    /// whatever it was given: going Dark → Auto in daylight left the Settings
    /// sheet dark until it was dismissed. Forcing a scheme worked; releasing one
    /// did not.
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .light: .light
        case .dark:  .dark
        case .auto:  .unspecified
        }
    }

    /// Applies the choice to the window, which is what makes it one change
    /// rather than several.
    ///
    /// `.preferredColorScheme` is per-*presentation*: the app root got one
    /// timing and the Settings sheet another, and you could watch them repaint
    /// at different speeds. A sheet lives in the same `UIWindow` as the content
    /// behind it, so overriding the style there moves everything together —
    /// no second application inside `SettingsView`, and no sheet left behind.
    ///
    /// Wrapped in an explicit cross-dissolve because the bare property change is
    /// abrupt. UIKit snapshots the window and fades, so the whole screen — sheet
    /// and all — crosses over as one image.
    @MainActor
    static func apply(_ appearance: Appearance, animated: Bool = true) {
        let style = appearance.interfaceStyle
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)

        for window in windows where window.overrideUserInterfaceStyle != style {
            guard animated else {
                window.overrideUserInterfaceStyle = style
                continue
            }
            UIView.transition(
                with: window,
                duration: 0.5,
                options: [.transitionCrossDissolve, .allowAnimatedContent]
            ) {
                window.overrideUserInterfaceStyle = style
            }
        }
    }

    /// Shared by the app root, which applies it, and Settings, which sets it.
    /// Both read the same `UserDefaults` key, so the change lands immediately.
    static let storageKey = "appearance"
}
