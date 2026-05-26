import Foundation

/// ``Backend`` for Ollama's native `/api/chat` endpoint.
///
/// Structurally close to ``ChatCompletionsBackend`` — a `messages` array, tool calls
/// on the assistant message — but with three native differences this adapter handles:
///
/// 1. Tool-call ``NCFunctionCall/arguments`` arrive as a JSON **object**, not a
///    string, so they are re-serialized with ``jsonString(_:)`` to fit the normalized
///    string convention.
/// 2. The chain-of-thought is in ``NCMessage/thinking`` rather than `reasoning`.
/// 3. The response carries token/timing fields (``NCResponse/eval_count`` and friends),
///    which are formatted into ``AssistantTurn/stats`` for display.
///
/// Tool results are sent back as `role: "tool"` messages tagged with
/// ``NCMessage/tool_name``. Streaming is disabled so a single JSON object is returned.
final class OllamaChatBackend: Backend {
    let label = "/api/chat"

    /// The Ollama model tag sent in requests.
    private let modelTag: String

    /// The running conversation, seeded with the ``systemPrompt``.
    private var messages: [Message] = [Message(role: "system", content: systemPrompt)]

    /// Creates a backend targeting a specific model.
    /// - Parameter model: The Ollama model tag (see ``LLM/tag``).
    init(model: String) { modelTag = model }

    func addUserMessage(_ text: String) {
        messages.append(Message(role: "user", content: text))
    }

    func addToolResults(_ results: [ToolResult]) {
        for r in results {
            messages.append(Message(role: "tool", content: r.output, tool_name: r.name))
        }
    }

    /// Sends the conversation, records the reply, and normalizes it (including stats).
    ///
    /// The assistant turn is appended to ``messages`` before returning; `thinking` is
    /// stripped from the stored copy so it is shown once but not resent. The native
    /// timing fields are formatted into a one-line ``AssistantTurn/stats`` summary.
    ///
    /// - Parameters:
    ///   - tools: The tools to advertise this turn.
    ///   - responseFormat: An optional schema passed straight through as `format`
    ///     (the native endpoint takes the schema object directly).
    /// - Returns: The reply as an ``AssistantTurn``, with `stats` populated when the
    ///   server reported token counts.
    /// - Throws: ``AgentError`` on transport or decoding failure.
    func step(tools: [ToolSpec], responseFormat: JSONValue?) async throws -> AssistantTurn {
        // The tool schema is identical to chat/completions (nested under "function"),
        // so we reuse Tool from OpenAIChatCompletionsBackend.
        let request = Request(model: modelTag, messages: messages,
                                tools: tools.map(OpenAIChatCompletionsBackend.Tool.init), stream: false,
                                format: responseFormat)
        let data = try await HTTPClient.postJSON(request, to: "/api/chat")
        let reply = try JSONDecoder().decode(Response.self, from: data)

        var assistant = reply.message
        let thinking = assistant.thinking
        assistant.thinking = nil                // keep history clean; don't resend the CoT
        messages.append(assistant)              // preserve the assistant turn (may carry tool_calls)

        let calls = (assistant.tool_calls ?? []).map { tc in
            ToolInvocation(id: tc.id ?? "", name: tc.function.name,
                           arguments: jsonString(tc.function.arguments))   // object → string
        }

        var stats: String? = nil
        if let gen = reply.eval_count {
            let genSeconds = Double(reply.eval_duration ?? 0) / 1_000_000_000
            let toksPerSec = genSeconds > 0 ? Double(gen) / genSeconds : 0
            let total = Double(reply.total_duration ?? 0) / 1_000_000_000
            stats = String(format: "%d prompt + %d gen tokens · %.1f tok/s · %.2fs",
                           reply.prompt_eval_count ?? 0, gen, toksPerSec, total)
        }

        return AssistantTurn(text: assistant.content ?? "", reasoning: thinking,
                             toolCalls: calls, stats: stats)
    }
}

// MARK: - Wire models (/api/chat)

extension OllamaChatBackend {

    /// A native chat message. One type serves every role; `nil` fields are omitted from
    /// the encoded JSON.
    struct Message: Codable {
        /// The role: `"system"`, `"user"`, `"assistant"`, or `"tool"`.
        var role: String
        /// The text content. May be empty on an assistant turn that only calls tools.
        var content: String?
        /// The model's chain-of-thought (native field name). Stripped before resending.
        var thinking: String?
        /// Tool calls requested by the assistant, present only on assistant messages.
        var tool_calls: [ToolCall]?
        /// On a `role: "tool"` message, the name of the tool whose result this carries.
        var tool_name: String?

        /// Creates a message, defaulting every field but `role` to `nil` (and thus omitted
        /// from the encoded JSON).
        init(role: String, content: String? = nil, thinking: String? = nil,
             tool_calls: [ToolCall]? = nil, tool_name: String? = nil) {
            self.role = role; self.content = content; self.thinking = thinking
            self.tool_calls = tool_calls; self.tool_name = tool_name
        }
    }

    /// A native tool call on an assistant message.
    struct ToolCall: Codable {
        /// A call identifier when the server provides one; native responses may omit it.
        let id: String?
        /// The function name and arguments.
        let function: FunctionCall
    }

    /// The function name and arguments of an ``ToolCall``.
    struct FunctionCall: Codable {
        /// The tool name the model wants to call.
        let name: String
        /// The arguments as a JSON **object** — unlike the OpenAI endpoints, which return a
        /// string. Re-serialized with ``jsonString(_:)`` to fit the normalized convention.
        let arguments: JSONValue
    }

    /// The request body for `/api/chat`.
    struct Request: Encodable {
        /// The target model tag.
        let model: String
        /// The full conversation so far.
        let messages: [Message]
        /// The advertised tools — reuses ``OpenAIChatCompletionsBackend.Tool`` since the native schema is identical to
        /// chat/completions (nested under `"function"`).
        let tools: [OpenAIChatCompletionsBackend.Tool]
        /// Whether to stream; always `false` so the server returns one JSON object.
        let stream: Bool
        /// Optional structured-output schema; the native endpoint takes the schema object
        /// directly as `format`. Omitted from the JSON when `nil`.
        let format: JSONValue?
    }

    /// The top-level response body for `/api/chat`.
    ///
    /// Beyond the assistant ``message``, the native endpoint reports rich run statistics
    /// (durations in **nanoseconds**, token counts) that ``NativeChatBackend/step()``
    /// formats for display.
    struct Response: Decodable {
        /// The assistant's reply for this turn.
        let message: Message
        /// Why generation stopped (for example `"stop"`); informational.
        let done_reason: String?
        /// Total wall-clock time for the request, in nanoseconds.
        let total_duration: Int?
        /// Time spent loading the model, in nanoseconds.
        let load_duration: Int?
        /// Number of tokens in the prompt that were evaluated.
        let prompt_eval_count: Int?
        /// Time spent evaluating the prompt, in nanoseconds.
        let prompt_eval_duration: Int?
        /// Number of tokens generated in the response.
        let eval_count: Int?
        /// Time spent generating the response, in nanoseconds (used to derive tokens/sec).
        let eval_duration: Int?
    }
}
