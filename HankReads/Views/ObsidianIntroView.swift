import SwiftUI

/// The screen behind "Connect an Obsidian vault" — three things worth knowing
/// before the folder picker appears, then Continue hands over to it.
///
/// It's the **"What's New" layout Apple uses after an update**: a big symbol, a
/// large centred title, a column of symbol-plus-paragraph rows, and one
/// prominent button pinned to the bottom.
///
/// **There is no system component for this.** Checked against the iOS 26.2 SDK:
/// nothing in SwiftUI, UIKit or any framework in it vends a what's-new,
/// onboarding or welcome sheet (the only "Onboarding" symbols in the whole SDK
/// belong to Matter's setup payloads). Apple's own screens come from a private
/// framework, so this is hand-built on purpose — see CLAUDE.md before going
/// looking again.
struct ObsidianIntroView: View {
    /// Called on Continue, **before** the sheet dismisses. Settings uses it to
    /// arm the folder picker for the sheet's `onDismiss` — presenting the
    /// importer from in here would put it on a hierarchy that's going away.
    let onContinue: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                    .padding(.top, 32)
                    .padding(.bottom, 40)

                VStack(alignment: .leading, spacing: 28) {
                    ForEach(Self.points, id: \.title) { point in
                        row(point)
                    }
                }
                // Roomier than the form behind it: this reads as a full page,
                // not a list of settings.
                .padding(.horizontal, 12)
            }
            .padding(.horizontal, 20)
            // Clears the button's inset, so the last row can scroll out from
            // under it on a small screen or at a large type size.
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                // Order matters: arm the picker, *then* dismiss. The sheet's
                // `onDismiss` reads the flag this sets.
                onContinue()
                dismiss()
            } label: {
                Text("Continue")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 8)
            // The rows scroll under it, so it needs something behind it.
            .background(.bar)
        }
    }

    private var header: some View {
        VStack(spacing: 16) {
            Image(systemName: "note.text")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            Text("Connect an Obsidian Vault")
                // Matches the button that opened it, so it's obvious where you
                // landed.
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
        }
    }

    private func row(_ point: Point) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: point.symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                // A fixed column, so the paragraphs line up however wide the
                // symbols happen to be.
                .frame(width: 34, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(point.title)
                    .font(.headline)
                Text(point.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // One VoiceOver stop per point rather than two.
        .accessibilityElement(children: .combine)
    }

    private struct Point {
        let symbol: String
        let title: String
        let detail: String
    }

    /// Says "pick the folder" rather than "enter the path" because there is no
    /// path to enter, and states the read-only promise plainly — it's the one
    /// thing worth being certain of before handing an app your notes.
    private static let points: [Point] = [
        Point(
            symbol: "folder",
            title: "Choose your vault",
            detail: "Point HankReads at the folder Obsidian keeps your vault in. "
                + "It lives in Obsidian's own iCloud container, so it has to be "
                + "picked here — there's no path to type."
        ),
        Point(
            symbol: "doc.text.magnifyingglass",
            title: "Notes match themselves up",
            detail: "A book shows its note when a Markdown file is named after the "
                + "book's title. Capitals don't matter, subfolders are searched, "
                + "and there's nothing to link up by hand."
        ),
        Point(
            symbol: "lock",
            title: "Read-only, always",
            detail: "HankReads only ever reads. It never creates, edits, renames, "
                + "moves or deletes anything in your vault — a book with no note "
                + "simply shows none."
        ),
    ]
}
