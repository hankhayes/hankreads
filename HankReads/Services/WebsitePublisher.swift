import Foundation
import Security

/// Puts `ReadingFeed` on the web, for the owner's website to show, on a tap of
/// Publish in Settings (added 2026-12-18).
///
/// **The feed is one file in a GitHub gist**, `reading.json`, replaced with
/// `PATCH /gists/{id}`. No server and no worker: the site fetches the gist's
/// stable raw URL in the browser, which GitHub serves with
/// `Access-Control-Allow-Origin: *` and a five-minute cache (checked
/// 2026-12-18).
///
/// Rejected: committing the file to the site's own repo. Cloudflare Pages would
/// redeploy on every publish, and the owner's local clone would fall behind, so
/// the next `git push` from it would be refused until it pulled.
///
/// **On request only.** Nothing publishes in the background; a library edit
/// reaches the site when the owner says so. That was the ask, and a failure is
/// then always on screen.
///
/// The token is a **classic GitHub token with only the `gist` scope**, kept in
/// the Keychain, this device only. GitHub's docs name that scope for writing
/// gists and say nothing about fine-grained tokens. The gist id and owner are
/// public anyway and live in `UserDefaults`. Device settings, like the backup
/// folder, so not in the backup.
@MainActor
@Observable
final class WebsitePublisher {
    private static let gistKey = "websiteGistID"
    private static let ownerKey = "websiteGistOwner"
    private static let dateKey = "websiteLastPublished"

    /// The file in the gist. The site's URL ends with it, so renaming it breaks
    /// the site.
    nonisolated static let filename = "reading.json"

    private(set) var gistID: String?
    /// The gist owner's login, from GitHub's answer to the first publish. The
    /// raw URL needs it, which is why `feedURL` is nil until then.
    private(set) var owner: String?
    private(set) var lastPublishedAt: Date?
    private(set) var lastOutcome: Outcome?
    private(set) var isWorking = false

    private var token: String?
    private let defaults: UserDefaults

    var isConfigured: Bool { gistID != nil && token != nil }
    var hasToken: Bool { token != nil }

    enum Outcome: Sendable, Equatable {
        case published(books: Int)
        case failed(String)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        gistID = defaults.string(forKey: Self.gistKey)
        owner = defaults.string(forKey: Self.ownerKey)
        lastPublishedAt = defaults.object(forKey: Self.dateKey) as? Date
        token = Keychain.read()
    }

    /// The address the website fetches. **This one, not the gist page's Raw
    /// button**: that links to a URL pinned to one revision, which never
    /// changes after a publish.
    var feedURL: URL? {
        guard let owner, let gistID else { return nil }
        return Self.feedURL(owner: owner, gistID: gistID)
    }

    nonisolated static func feedURL(owner: String, gistID: String) -> URL? {
        URL(string: "https://gist.githubusercontent.com/\(owner)/\(gistID)/raw/\(filename)")
    }

    // MARK: - Setting up

    /// Saves the gist (a URL or a bare id) and the token. A blank token keeps
    /// the one already saved, so changing the gist doesn't mean pasting the
    /// token again.
    func configure(gist: String, token newToken: String) throws {
        guard let id = Self.gistID(from: gist) else { throw PublishError.badGist }
        let trimmed = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || token != nil else { throw PublishError.noToken }

        if !trimmed.isEmpty {
            try Keychain.write(trimmed)
            token = trimmed
        }
        if id != gistID {
            // A different gist: the owner and the last publish were about the
            // old one.
            gistID = id
            defaults.set(id, forKey: Self.gistKey)
            owner = nil
            lastPublishedAt = nil
            defaults.removeObject(forKey: Self.ownerKey)
            defaults.removeObject(forKey: Self.dateKey)
        }
        lastOutcome = nil
    }

    func forget() {
        Keychain.delete()
        token = nil
        gistID = nil
        owner = nil
        lastPublishedAt = nil
        lastOutcome = nil
        for key in [Self.gistKey, Self.ownerKey, Self.dateKey] {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: - Publishing

    func publish(_ feed: ReadingFeed) async {
        guard let gistID, let token, !isWorking else { return }
        // Settings disables the button too. An empty feed would clear the list
        // on the site, which is what a fresh install would do before a restore.
        guard !feed.isEmpty else { return }

        isWorking = true
        defer { isWorking = false }

        do {
            let request = try Self.request(gistID: gistID, token: token, feed: feed)
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error = PublishError(status: status) { throw error }

            if let login = Self.ownerLogin(from: data) {
                owner = login
                defaults.set(login, forKey: Self.ownerKey)
            }
            let now = Date()
            lastPublishedAt = now
            defaults.set(now, forKey: Self.dateKey)
            lastOutcome = .published(books: feed.reading.count + feed.finished.count)
        } catch {
            lastOutcome = .failed(error.localizedDescription)
        }
    }

    // MARK: - The wire, kept static so the harness can check it

    /// `PATCH /gists/{id}` replacing `reading.json`'s content. A file left out
    /// of the body is untouched, and so is the gist's description.
    nonisolated static func request(gistID: String, token: String, feed: ReadingFeed) throws -> URLRequest {
        struct Body: Encodable {
            struct File: Encodable { var content: String }
            var files: [String: File]
        }
        let content = String(decoding: try feed.encoded(), as: UTF8.self)

        var request = URLRequest(url: URL(string: "https://api.github.com/gists/\(gistID)")!)
        request.httpMethod = "PATCH"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Body(files: [filename: .init(content: content)]))
        return request
    }

    /// `owner.login` from GitHub's answer. Nil for anything else, which only
    /// costs the feed URL until the next publish.
    nonisolated static func ownerLogin(from data: Data) -> String? {
        struct Gist: Decodable {
            struct Owner: Decodable { var login: String }
            var owner: Owner?
        }
        return (try? JSONDecoder().decode(Gist.self, from: data))?.owner?.login
    }

    /// The gist's id from whatever was pasted: the id itself, the gist's page
    /// (`gist.github.com/<user>/<id>`, with or without a revision or `#file-…`
    /// fragment), or a raw URL (`gist.githubusercontent.com/<user>/<id>/raw/…`).
    ///
    /// Gist ids are hex (old ones are decimal, which is hex too). Anything else
    /// is nil, so a username or a typo can't be saved as an id.
    nonisolated static func gistID(from input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        func isID(_ s: some StringProtocol) -> Bool {
            s.count >= 5 && s.allSatisfy(\.isHexDigit)
        }

        if isID(text) { return text.lowercased() }

        guard let url = URL(string: text.contains("://") ? text : "https://\(text)"),
              let host = url.host?.lowercased()
        else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }

        let candidate: String? = switch host {
        // <id>, or <user>/<id>[/<revision>]
        case "gist.github.com":            parts.count == 1 ? parts[0] : parts.dropFirst().first
        // <user>/<id>/raw/…
        case "gist.githubusercontent.com": parts.dropFirst().first
        default:                           nil
        }
        guard let candidate, isID(candidate) else { return nil }
        return candidate.lowercased()
    }
}

enum PublishError: Error, LocalizedError, Equatable {
    case badGist
    case noToken
    case unauthorized
    case forbidden
    case notFound
    case rejected
    case unexpected(Int)

    /// Nil for success. GitHub answers 404, not 403, for a gist the token can't
    /// see, so a wrong id and a token without access read the same way.
    init?(status: Int) {
        switch status {
        case 200..<300: return nil
        case 401:       self = .unauthorized
        case 403:       self = .forbidden
        case 404:       self = .notFound
        case 422:       self = .rejected
        default:        self = .unexpected(status)
        }
    }

    var errorDescription: String? {
        switch self {
        case .badGist:
            "That isn't a gist. Paste the gist's address or its id."
        case .noToken:
            "Paste a GitHub token with the gist scope."
        case .unauthorized:
            "GitHub didn't accept the token. It may have expired or been revoked."
        case .forbidden:
            "The token isn't allowed to edit gists. It needs the gist scope."
        case .notFound:
            "GitHub found no gist with that id that this token can edit."
        case .rejected:
            "GitHub refused the update."
        case .unexpected(let status):
            "GitHub answered with an error (HTTP \(status))."
        }
    }
}

/// The token's one Keychain item. **This device only**
/// (`…AfterFirstUnlockThisDeviceOnly`), so it neither syncs nor rides a device
/// backup to a new phone: you paste it again there.
private enum Keychain {
    /// Computed: a `static let` of `[String: Any]` isn't `Sendable`.
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.hank.HankReads.website",
            kSecAttrAccount as String: "github-token",
        ]
    }

    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ token: String) throws {
        delete()
        var q = query
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

private struct KeychainError: Error, LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        "The token couldn't be saved (\(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"))."
    }
}
