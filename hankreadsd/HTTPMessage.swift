import Foundation

/// A minimal HTTP/1.1 request parser and response builder — the same shape as
/// Library's. No chunked encoding and no keep-alive: every response closes the
/// connection. That is plenty for one phone talking to one mac mini, and it
/// keeps a third-party server dependency out of the house.
struct HTTPRequest: Sendable {
    let method: String
    let path: String
    let query: [String: String]
    /// Header names are lowercased — HTTP header names are case-insensitive
    /// and callers shouldn't have to guess how the client capitalized them.
    let headers: [String: String]
    let body: Data

    /// Parses a request from accumulated bytes.
    ///
    /// Returns `nil` when the buffer doesn't hold a complete request *yet*
    /// (headers unterminated, or fewer body bytes than `Content-Length`) —
    /// the caller keeps reading. Throws only when the bytes can't be a valid
    /// request at all.
    static func parse(_ buffer: Data) throws -> HTTPRequest? {
        let terminator = Data("\r\n\r\n".utf8)
        guard let headEnd = buffer.range(of: terminator) else { return nil }

        let headData = buffer[buffer.startIndex..<headEnd.lowerBound]
        guard let head = String(data: headData, encoding: .utf8) else {
            throw HTTPError.malformed
        }

        var lines = head.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { throw HTTPError.malformed }

        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { throw HTTPError.malformed }
        let method = String(requestLine[0]).uppercased()
        let target = String(requestLine[1])

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon]
                .trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        var path = target
        var query: [String: String] = [:]
        if let components = URLComponents(string: target) {
            path = components.path
            for item in components.queryItems ?? [] {
                query[item.name] = item.value ?? ""
            }
        }

        let declaredLength = headers["content-length"].flatMap(Int.init) ?? 0
        let bodyStart = headEnd.upperBound
        let available = buffer.distance(from: bodyStart, to: buffer.endIndex)
        guard available >= declaredLength else { return nil }  // keep reading

        let bodyEnd = buffer.index(bodyStart, offsetBy: declaredLength)
        let body = Data(buffer[bodyStart..<bodyEnd])

        return HTTPRequest(
            method: method, path: path, query: query,
            headers: headers, body: body
        )
    }

    /// The bearer token, if the client sent one.
    var bearerToken: String? {
        guard let value = headers["authorization"],
              value.lowercased().hasPrefix("bearer ") else { return nil }
        return String(value.dropFirst("bearer ".count))
            .trimmingCharacters(in: .whitespaces)
    }
}

struct HTTPResponse: Sendable {
    var status: Int
    var body: Data
    var contentType: String = "application/json"

    static func json(_ status: Int, _ body: Data) -> HTTPResponse {
        HTTPResponse(status: status, body: body)
    }

    /// A small `{"ok":…, "error":…}` payload, hand-built so error paths can't
    /// themselves fail to encode.
    static func message(_ status: Int, ok: Bool, _ text: String) -> HTTPResponse {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let key = ok ? "status" : "error"
        let json = "{\"ok\":\(ok),\"\(key)\":\"\(escaped)\"}"
        return HTTPResponse(status: status, body: Data(json.utf8))
    }

    func serialized() -> Data {
        var out = Data()
        out.append(Data("HTTP/1.1 \(status) \(Self.reason(status))\r\n".utf8))
        out.append(Data("Content-Type: \(contentType)\r\n".utf8))
        out.append(Data("Content-Length: \(body.count)\r\n".utf8))
        out.append(Data("Connection: close\r\n\r\n".utf8))
        out.append(body)
        return out
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 413: "Payload Too Large"
        case 500: "Internal Server Error"
        default:  "Status"
        }
    }
}

enum HTTPError: Error {
    case malformed
}
