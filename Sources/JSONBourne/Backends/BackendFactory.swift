import Foundation

struct BackendFactory {

    /// Constructs a ``Backend`` from a user-supplied name, targeting the given model.
    ///
    /// This is the single registration point for endpoints; add a `case` here (and a new
    /// `Backend`-conforming type) to support another endpoint such as `/api/generate`.
    ///
    /// - Parameters:
    ///   - name: The backend selector (several aliases accepted per backend).
    ///   - model: The Ollama model tag to target (see ``LLM/tag``).
    /// - Returns: A fresh backend instance, or `nil` if `name` is unrecognized.
    static func makeBackend(_ name: String, model: String) -> Backend? {
        switch name {
        case "chat", "chat-completions", "completions":
            return OpenAIChatCompletionsBackend(model: model)
        case "responses":
            return OpenAIResponsesBackend(model: model)
        case "native", "api-chat", "ollama":
            return OllamaChatBackend(model: model)
        default:
            return nil
        }
    }
}
