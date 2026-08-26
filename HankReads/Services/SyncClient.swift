import Foundation

/// Where the mac mini lives. Editable in Settings; persisted in `UserDefaults`.
struct ServerSettings: Sendable, Equatable {
    var host: String
    var port: Int
    var token: String

    var isConfigured: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty && !token.isEmpty
    }

    var baseURL: URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host.trimmingCharacters(in: .whitespaces)
        components.port = port
        return components.url
    }

    // MARK: Persistence

    private enum Keys {
        static let host = "serverHost"
        static let port = "serverPort"
        static let token = "serverToken"
    }

    static let defaultPort = 8780

    static func load() -> ServerSettings {
        let defaults = UserDefaults.standard
        // `integer(forKey:)` rather than `object(forKey:) as? Int`: the value
        // isn't always stored as a number. Launch arguments land in
        // NSArgumentDomain as **strings**, so the `as? Int` cast fails and
        // silently falls back to the default port — which looks exactly like
        // "the server is down". `integer(forKey:)` coerces either shape.
        let storedPort = defaults.integer(forKey: Keys.port)
        return ServerSettings(
            host: defaults.string(forKey: Keys.host) ?? "",
            port: storedPort > 0 ? storedPort : defaultPort,
            token: defaults.string(forKey: Keys.token) ?? ""
        )
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(host, forKey: Keys.host)
        defaults.set(port, forKey: Keys.port)
        defaults.set(token, forKey: Keys.token)
    }
}

/// Talks to `hankreadsd`. One call does everything: push pending writes, get
/// the canonical library back.
struct SyncClient: Sendable {
    var session: URLSession = .shared

    /// Pushes `mutations` and returns the server's canonical snapshot.
    /// Pass an empty array for a plain fetch.
    func sync(
        mutations: [Mutation],
        since version: Int,
        settings: ServerSettings
    ) async throws -> LibrarySnapshot {
        guard settings.isConfigured, let baseURL = settings.baseURL else {
            throw SyncError.notConfigured
        }

        var request = URLRequest(url: baseURL.appending(path: "sync"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(settings.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Short: a phone shouldn't hang on an unreachable home server. The
        // cache is already on screen, so a failed sync costs nothing.
        request.timeoutInterval = 15
        request.httpBody = try WireFormat.encoder()
            .encode(SyncRequest(since: version, mutations: mutations))

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SyncError.badResponse
        }
        guard http.statusCode != 401 else { throw SyncError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            throw SyncError.httpStatus(http.statusCode)
        }

        return try WireFormat.decoder().decode(SyncResponse.self, from: data).snapshot
    }

    /// Unauthenticated liveness check, for the Settings screen's "Test" button.
    func health(settings: ServerSettings) async -> Bool {
        guard let baseURL = settings.baseURL else { return false }
        var request = URLRequest(url: baseURL.appending(path: "health"))
        request.timeoutInterval = 8
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }
}

enum SyncError: Error, LocalizedError {
    case notConfigured
    case badResponse
    case unauthorized
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .notConfigured: "No server configured yet."
        case .badResponse:   "The server sent something unreadable."
        case .unauthorized:  "The server rejected the token."
        case .httpStatus(let code): "The server returned HTTP \(code)."
        }
    }
}
