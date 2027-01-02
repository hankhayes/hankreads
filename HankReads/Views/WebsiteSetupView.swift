import SwiftUI

/// The gist and token `WebsitePublisher` publishes with (added 2026-12-18).
///
/// Saving checks only that the gist id is well formed and a token exists. The
/// first Publish is what proves they work. GitHub is the only thing that
/// can say, and Settings shows its answer.
struct WebsiteSetupView: View {
    @Environment(WebsitePublisher.self) private var publisher
    @Environment(\.dismiss) private var dismiss

    @State private var gist = ""
    @State private var token = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Gist address or id", text: $gist)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Gist")
                } footer: {
                    Text("Make a secret gist at gist.github.com holding one file, "
                         + "\(WebsitePublisher.filename). Publishing replaces that file "
                         + "and leaves the rest of the gist alone.")
                }

                Section {
                    // A blank field keeps the saved token: changing the gist
                    // shouldn't mean finding the token again.
                    SecureField(publisher.hasToken ? "Leave blank to keep the saved token" : "Token",
                                text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("GitHub token")
                } footer: {
                    Text("A classic personal access token with only the gist scope, from "
                         + "GitHub's Settings → Developer settings. It's kept in this "
                         + "iPhone's Keychain and isn't backed up.")
                }

                if let error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            .navigationTitle("Website")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(WebsitePublisher.gistID(from: gist) == nil
                                  || (token.isEmpty && !publisher.hasToken))
                }
            }
            .onAppear { gist = publisher.gistID ?? "" }
        }
    }

    private func save() {
        do {
            try publisher.configure(gist: gist, token: token)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
