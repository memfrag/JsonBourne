import Foundation

struct AgentConfig {
    /// Base URL of the local Ollama server.
    ///
    /// Every backend builds its endpoint by appending a path to this (for example
    /// `"/v1/chat/completions"` or `"/api/chat"`). Ollama listens here by default; point
    /// it elsewhere to target a remote host or a different port.
    static let ollamaBase = "http://localhost:11434"

    /// Maximum number of model round-trips per user turn before the loop gives up.
    ///
    /// Each iteration is one request to the model. If the model keeps requesting tools
    /// without ever producing a final answer, this bound stops it from looping forever.
    static let maxToolIterations = 12

    /// Upper bound on the number of characters a single tool result may feed back to the
    /// model, applied by ``readFile(_:)``.
    ///
    /// Without a cap, a large file could blow past the model's context window in one
    /// call. Output beyond this length is truncated with a trailing `…[truncated]` marker.
    static let maxToolOutput = 20_000
}
