import Foundation

/// ``Backend`` for the OpenAI-compatible `/v1/chat/completions` endpoint.
///
/// Conversation state is a `messages` array in which every role
/// (`system`/`user`/`assistant`/`tool`) is a ``CCMessage``. Tool calls ride on the
/// assistant message's ``CCMessage/tool_calls``; each result is sent back as a
/// `role: "tool"` message tagged with the originating ``ToolCall/id``.
///
/// - Note: On this endpoint, tool-call arguments are a JSON-encoded **string** (see
///   ``FunctionCall/arguments``), which is the convention the rest of the agent
///   normalizes on.
final class OpenAIChatCompletionsBackend: Backend {
    let label = "/v1/chat/completions"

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
            messages.append(Message(role: "tool", content: r.output, tool_call_id: r.id))
        }
    }

    /// Sends the conversation, records the assistant reply, and normalizes it.
    ///
    /// The assistant message (including any `tool_calls`) is appended to ``messages``
    /// before returning, so the history is consistent before tool results are added.
    /// The model's `reasoning` is stripped from the stored copy so the chain-of-thought
    /// is shown once but never resent.
    ///
    /// - Parameters:
    ///   - tools: The tools to advertise this turn.
    ///   - responseFormat: An optional schema attached as `response_format`.
    /// - Returns: The reply as an ``AssistantTurn`` (`stats` is always `nil` here).
    /// - Throws: ``AgentError`` on transport/API failure, or if the response has no choices.
    func step(tools: [ToolSpec], responseFormat: JSONValue?) async throws -> AssistantTurn {
        let request = Request(model: modelTag, messages: messages,
                                tools: tools.map(Tool.init), stream: false,
                                response_format: responseFormat.map(ResponseFormat.init))
        let data = try await HTTPClient.postJSON(request, to: "/v1/chat/completions")
        guard let choice = try JSONDecoder().decode(Response.self, from: data).choices.first else {
            throw AgentError.api("no choices in response")
        }

        var assistant = choice.message
        let reasoning = assistant.reasoning
        assistant.reasoning = nil               // keep history clean; don't resend the CoT
        messages.append(assistant)              // preserve the assistant turn (may carry tool_calls)

        let calls = (assistant.tool_calls ?? []).map {
            ToolInvocation(id: $0.id, name: $0.function.name, arguments: $0.function.arguments)
        }
        return AssistantTurn(text: assistant.content ?? "", reasoning: reasoning, toolCalls: calls, stats: nil)
    }
}

// MARK: - Wire models (chat/completions)

extension OpenAIChatCompletionsBackend {

    /// A single chat message. One type serves every role; the optional fields are
    /// populated only as each role requires, and omitted from JSON when `nil`.
    struct Message: Codable {
        /// The role: `"system"`, `"user"`, `"assistant"`, or `"tool"`.
        var role: String
        /// The text content. May be empty on an assistant turn that only calls tools.
        var content: String?
        /// The model's chain-of-thought, returned by gemma on assistant turns. Stripped
        /// before the message is resent.
        var reasoning: String?
        /// Tool calls requested by the assistant, present only on assistant messages.
        var tool_calls: [ToolCall]?
        /// On a `role: "tool"` message, the ``ToolCall/id`` this result answers.
        var tool_call_id: String?

        /// Creates a message, defaulting every field but `role` to `nil` (and thus omitted
        /// from the encoded JSON).
        init(role: String, content: String? = nil, reasoning: String? = nil,
             tool_calls: [ToolCall]? = nil, tool_call_id: String? = nil) {
            self.role = role; self.content = content; self.reasoning = reasoning
            self.tool_calls = tool_calls; self.tool_call_id = tool_call_id
        }
    }

    /// A tool call as returned on an assistant message.
    struct ToolCall: Codable {
        /// Provider-assigned identifier, echoed back on the matching `tool` result message.
        let id: String
        /// The call type; always `"function"` for function tools.
        let type: String
        /// The function name and arguments.
        let function: FunctionCall
    }

    /// The function name and arguments of a ``ToolCall``.
    struct FunctionCall: Codable {
        /// The tool name the model wants to call.
        let name: String
        /// The arguments, JSON-encoded as a **string** (parsed again before dispatch).
        let arguments: String
    }

    /// A tool advertised to the model, in the chat/completions shape that nests the
    /// function fields under a `"function"` object.
    struct Tool: Encodable {
        /// The tool type; always `"function"`.
        let type = "function"
        /// The nested function definition.
        let function: FunctionSpec

        /// Wraps an endpoint-neutral ``ToolSpec`` into the nested chat/completions shape.
        /// - Parameter spec: The tool to advertise.
        init(_ spec: ToolSpec) {
            function = FunctionSpec(name: spec.name, description: spec.description, parameters: spec.parameters)
        }
    }

    /// The inner function definition of a ``Tool``.
    struct FunctionSpec: Encodable {
        /// The tool name.
        let name: String
        /// The natural-language description shown to the model.
        let description: String
        /// The JSON Schema for the tool's arguments.
        let parameters: JSONValue
    }

    /// The request body for `/v1/chat/completions`.
    struct Request: Encodable {
        /// The target model tag.
        let model: String
        /// The full conversation so far.
        let messages: [Message]
        /// The advertised tools.
        let tools: [Tool]
        /// Whether to stream the response; always `false` here (we want one JSON object).
        let stream: Bool
        /// Optional structured-output schema; omitted from the JSON when `nil`.
        let response_format: ResponseFormat?
    }

    /// The `response_format` envelope requesting JSON-schema-structured output.
    struct ResponseFormat: Encodable {
        /// The format type; always `"json_schema"`.
        let type = "json_schema"
        /// The named schema spec.
        let json_schema: JSONSchema

        /// Wraps a schema into the `json_schema` envelope (named `result`, strict).
        /// - Parameter schema: The JSON Schema the output should match.
        init(_ schema: JSONValue) {
            json_schema = JSONSchema(name: "result", strict: true, schema: schema)
        }
    }

    /// The named JSON-schema spec inside a ``ResponseFormat``.
    struct JSONSchema: Encodable {
        /// A label for the schema (required by the API).
        let name: String
        /// Whether to enforce the schema strictly.
        let strict: Bool
        /// The JSON Schema itself.
        let schema: JSONValue
    }

    /// The top-level response body for `/v1/chat/completions`.
    struct Response: Decodable {
        /// The completion choices; this client uses only the first.
        let choices: [Choice]
    }

    /// One completion choice.
    struct Choice: Decodable {
        /// The assistant message for this choice.
        let message: Message
        /// Why generation stopped (for example `"stop"` or `"tool_calls"`); informational.
        let finish_reason: String?
    }
}

