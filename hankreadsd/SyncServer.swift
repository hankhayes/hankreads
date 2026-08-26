import Foundation
import Network

/// The sync endpoint. `NWListener` rather than a third-party HTTP server, for
/// the same reason as Library's `IngestServer`: no Swift package dependencies.
///
/// It binds **all interfaces**, so it works over the LAN today and over a
/// Tailscale `utun` with no code change — just a different hostname on the
/// phone.
///
/// ```
/// GET  /health                                   → 200 {"ok":true}      (no auth)
/// GET  /library    Authorization: Bearer <token> → 200 {snapshot}       (read-only)
/// POST /sync       Authorization: Bearer <token> → 200 {snapshot}
///        body: {"since": <int>, "mutations": [ … ]}
/// ```
///
/// `/sync` is both push and pull: it applies whatever mutations the phone
/// brought and answers with the full canonical library. An empty `mutations`
/// array is therefore a plain fetch.
final class SyncServer {
    private let store: LibraryFileStore
    private let token: String
    private let port: NWEndpoint.Port
    private var listener: NWListener?

    /// A request body larger than this is refused outright — nothing legitimate
    /// comes close, and it caps what an unauthenticated peer can make us buffer.
    private static let maxBodyBytes = 8 * 1024 * 1024

    init(store: LibraryFileStore, token: String, port: UInt16) {
        self.store = store
        self.token = token
        self.port = NWEndpoint.Port(rawValue: port)!
    }

    func start() throws {
        let parameters = NWParameters.tcp
        // Let a restarted daemon rebind immediately instead of waiting out
        // TIME_WAIT on the previous socket.
        parameters.allowLocalEndpointReuse = true

        let listener = try NWListener(using: parameters, on: port)

        // Capture only Sendable values — never `self` — so the handler is
        // clean under Swift 6's isolation checking.
        let store = self.store
        let token = self.token
        listener.newConnectionHandler = { connection in
            Self.accept(connection, store: store, token: token)
        }
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                FileHandle.standardError.write(
                    Data("hankreadsd: listener failed: \(error)\n".utf8)
                )
                exit(1)
            }
        }
        listener.start(queue: .global())
        self.listener = listener
    }

    // MARK: - Connection handling

    private static func accept(
        _ connection: NWConnection, store: LibraryFileStore, token: String
    ) {
        connection.start(queue: .global())
        receive(connection, buffer: Data(), store: store, token: token)
    }

    /// Accumulates bytes until a complete request has arrived. A request can be
    /// split across TCP reads, so "parse returned nil" means *keep reading*,
    /// not *malformed*.
    private static func receive(
        _ connection: NWConnection, buffer: Data,
        store: LibraryFileStore, token: String
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            data, _, isComplete, error in

            var buffer = buffer
            if let data { buffer.append(data) }

            if error != nil {
                connection.cancel()
                return
            }

            if buffer.count > maxBodyBytes {
                respond(connection, .message(413, ok: false, "request too large"))
                return
            }

            do {
                if let request = try HTTPRequest.parse(buffer) {
                    Task {
                        let response = await route(request, store: store, token: token)
                        respond(connection, response)
                    }
                    return
                }
            } catch {
                respond(connection, .message(400, ok: false, "malformed request"))
                return
            }

            if isComplete {
                connection.cancel()
                return
            }
            receive(connection, buffer: buffer, store: store, token: token)
        }
    }

    private static func respond(_ connection: NWConnection, _ response: HTTPResponse) {
        connection.send(
            content: response.serialized(),
            completion: .contentProcessed { _ in connection.cancel() }
        )
    }

    // MARK: - Routing

    private static func route(
        _ request: HTTPRequest, store: LibraryFileStore, token: String
    ) async -> HTTPResponse {
        // Health is deliberately unauthenticated so Workshop (or curl) can
        // check liveness without holding a credential.
        if request.path == "/health" {
            return .message(200, ok: true, "healthy")
        }

        guard let presented = request.bearerToken,
              constantTimeEquals(presented, token) else {
            return .message(401, ok: false, "bad or missing token")
        }

        switch (request.method, request.path) {
        case ("GET", "/library"):
            let snapshot = await store.current
            return encode(SyncResponse(snapshot: snapshot))

        case ("POST", "/sync"):
            do {
                let body = try WireFormat.decoder()
                    .decode(SyncRequest.self, from: request.body)
                let snapshot = try await store.apply(body.mutations)
                return encode(SyncResponse(snapshot: snapshot))
            } catch {
                return .message(400, ok: false, "could not apply sync: \(error)")
            }

        case (_, "/library"), (_, "/sync"):
            return .message(405, ok: false, "method not allowed")

        default:
            return .message(404, ok: false, "no such route")
        }
    }

    private static func encode(_ response: SyncResponse) -> HTTPResponse {
        do {
            return .json(200, try WireFormat.encoder().encode(response))
        } catch {
            return .message(500, ok: false, "could not encode library")
        }
    }

    /// Compares without an early exit, so response timing doesn't leak how much
    /// of the token a caller guessed correctly.
    private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8), rhs = Array(b.utf8)
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for i in lhs.indices { difference |= lhs[i] ^ rhs[i] }
        return difference == 0
    }
}
