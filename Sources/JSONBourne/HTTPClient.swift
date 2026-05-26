import Foundation

struct HTTPClient {

    /// POSTs a JSON body to an Ollama path and returns the raw response data.
    ///
    /// Shared by all backends so the request/response plumbing lives in one place. The
    /// body is JSON-encoded; the response is returned undecoded for the caller to parse.
    ///
    /// - Parameters:
    ///   - body: Any `Encodable` request payload.
    ///   - path: The endpoint path to append to ``ollamaBase`` (for example `"/api/chat"`).
    /// - Returns: The raw response body on a 2xx status.
    /// - Throws: ``AgentError/http(_:_:)`` on a non-2xx status, ``AgentError/api(_:)`` if
    ///   the response is not an HTTP response, or an encoding/transport error.
    static func postJSON<Body: Encodable>(_ body: Body, to path: String) async throws -> Data {
        var req = URLRequest(url: URL(string: AgentConfig.ollamaBase + path)!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw AgentError.api("no HTTP response") }
        guard (200..<300).contains(http.statusCode) else {
            throw AgentError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "<no body>")
        }
        return data
    }
}
