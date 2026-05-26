import Foundation

/// Errors raised while talking to the Ollama server.
enum AgentError: Error, CustomStringConvertible {
    /// A non-2xx HTTP response, carrying the status code and the (possibly truncated)
    /// response body.
    case http(Int, String)
    /// A transport- or API-level problem with a human-readable message (for example a
    /// missing HTTP response, or an `error` object in a `/v1/responses` reply).
    case api(String)

    /// A printable description suitable for showing the user.
    var description: String {
        switch self {
        case let .http(code, body): return "HTTP \(code): \(body)"
        case let .api(message):     return "API error: \(message)"
        }
    }
}
