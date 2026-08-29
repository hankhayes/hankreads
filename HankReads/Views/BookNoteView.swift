import SwiftUI

/// One reading note from the Obsidian vault, rendered read-only.
///
/// Read-only on purpose: the vault is Obsidian's, notes are edited there, and a
/// second writer inviting sync conflicts over iCloud is the last thing this
/// wants to be. The Files button is the escape hatch — it hands the file to an
/// app that *can* edit it rather than growing an editor here.
struct BookNoteView: View {
    let note: ObsidianVault.Note

    @Environment(\.openURL) private var openURL
    @State private var revealFailed = false

    var body: some View {
        ScrollView {
            MarkdownText(note.text)
                .textSelection(.enabled)
                .padding()
        }
        // The real filename, not the book title — they differ whenever a title
        // holds a character Obsidian can't put in a filename.
        .navigationTitle(note.filename)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    reveal()
                } label: {
                    Image(systemName: "folder")
                }
                .accessibilityLabel("Show in Files")
            }
        }
        .alert("Couldn't open Files", isPresented: $revealFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The note is at \(note.url.path(percentEncoded: false)).")
        }
    }

    /// Opens the Files app at this note.
    ///
    /// `shareddocuments://` is the scheme Files registers for a path. It isn't
    /// documented, so the completion handler is load-bearing rather than
    /// decorative: if a future iOS drops it, this says so instead of a button
    /// that silently does nothing.
    ///
    /// Built through `URLComponents` so spaces and other characters in the path
    /// are percent-encoded — most note names have them.
    private func reveal() {
        var components = URLComponents()
        components.scheme = "shareddocuments"
        components.path = note.url.path(percentEncoded: false)

        guard let url = components.url else {
            revealFailed = true
            return
        }
        openURL(url) { accepted in
            revealFailed = !accepted
        }
    }
}
