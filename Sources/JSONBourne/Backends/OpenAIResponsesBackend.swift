import Foundation

/// ``Backend`` for the OpenAI-compatible `/v1/responses` endpoint.
///
/// This is the **non-stateful** flavor: there is no `previous_response_id` or
/// server-side conversation, so the entire ``RInputItem`` array is resent every turn.
/// The system prompt travels in the request's `instructions` field rather than as a
/// message. Tool calls and their results are represented as `function_call` and
/// `function_call_output` items in `input`.
///
/// - Important: After a tool call, the model's own `function_call` item must be
///   re-included in `input` (alongside the new `function_call_output`) for the next
///   request, or the result has nothing to attach to. ``step()`` handles this by
///   appending each call to ``input`` as it is parsed.
final class OpenAIResponsesBackend: Backend {

    let label = "/v1/responses"

    /// The Ollama model tag sent in requests.
    private let modelTag: String

    /// The running `input` array. Unlike the chat endpoints there is no seeded system
    /// message — the system prompt is sent separately as `instructions`.
    private var input: [InputItem] = []

    /// Creates a backend targeting a specific model.
    /// - Parameter model: The Ollama model tag (see ``LLM/tag``).
    init(model: String) {
        modelTag = model
    }

    func addUserMessage(_ text: String) {
        input.append(.message(role: "user", content: text))
    }

    func addToolResults(_ results: [ToolResult]) {
        for result in results {
            input.append(
                .functionCallOutput(callId: result.id, output: result.output)
            )
        }
    }

    /// Sends the `input` array, folds the heterogeneous `output` items into one turn,
    /// and records what is needed for the next request.
    ///
    /// The `output` is a mixed list of `reasoning`, `message`, and `function_call`
    /// items. Reasoning summaries and message text are concatenated; each
    /// `function_call` is both returned as a ``ToolInvocation`` and appended to
    /// ``input`` so it persists into the next turn. On a final (tool-free) turn the
    /// assistant text is appended too, preserving REPL context.
    ///
    /// - Parameters:
    ///   - tools: The tools to advertise this turn.
    ///   - responseFormat: An optional schema attached under `text.format`.
    /// - Returns: The reply as an ``AssistantTurn`` (`stats` is always `nil` here).
    /// - Throws: ``AgentError`` on transport failure or if the reply carries an `error`.
    func step(tools: [ToolSpec], responseFormat: JSONValue?) async throws -> AssistantTurn {
        let request = Request(
            model: modelTag,
            instructions: systemPrompt,
            input: input,
            tools: tools.map(Tool.init),
            store: false,
            stream: false,
            text: responseFormat.map(Text.init)
        )
        let data = try await HTTPClient.postJSON(request, to: "/v1/responses")
        let reply = try JSONDecoder().decode(Response.self, from: data)
        if let message = reply.error?.message { throw AgentError.api(message) }

        var text = "", reasoning = ""
        var calls: [ToolInvocation] = []
        for item in reply.output {                      // sort the heterogeneous output
            switch item.type {
            case "reasoning":
                reasoning += (item.summary ?? []).compactMap(\.text).joined(separator: "\n")
            case "message":
                text += (item.content ?? []).compactMap(\.text).joined()
            case "function_call":
                if let id = item.call_id, let name = item.name {
                    let args = item.arguments ?? "{}"
                    calls.append(ToolInvocation(id: id, name: name, arguments: args))
                    input.append(.functionCall(callId: id, name: name, arguments: args))  // re-include for next turn
                }
            default:
                break
            }
        }
        if calls.isEmpty && !text.isEmpty {
            input.append(.message(role: "assistant", content: text))   // keep REPL context
        }
        return AssistantTurn(text: text, reasoning: reasoning.isEmpty ? nil : reasoning, toolCalls: calls, stats: nil)
    }
}

// MARK: - Wire models (responses)

extension OpenAIResponsesBackend {

    /// An item in the request's `input` array.
    ///
    /// These are only ever **encoded** (built by this client and sent); the server's
    /// `output` items are decoded into ``OutputItem`` instead. A custom `encode(to:)`
    /// emits the discriminator-and-fields shape each case requires.
    enum InputItem: Encodable {

        /// A chat message. Encodes to `{"role": …, "content": …}` (no explicit `type`).
        case message(role: String, content: String)

        /// A previously returned tool call, re-included so its result has a referent.
        case functionCall(callId: String, name: String, arguments: String)

        /// The result of executing a tool call, keyed by the call id.
        case functionCallOutput(callId: String, output: String)

        private enum CodingKeys: String, CodingKey {
            case type
            case role
            case content
            case call_id
            case name
            case arguments
            case output
        }

        /// Encodes the item with the field set its `type` requires.
        /// - Parameter encoder: The encoder to write to.
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case let .message(role, content):                // {"role":..,"content":".."}
                try container.encode(role, forKey: .role)
                try container.encode(content, forKey: .content)
            case let .functionCall(callId, name, arguments):
                try container.encode("function_call", forKey: .type)
                try container.encode(callId, forKey: .call_id)
                try container.encode(name, forKey: .name)
                try container.encode(arguments, forKey: .arguments)
            case let .functionCallOutput(callId, output):
                try container.encode("function_call_output", forKey: .type)
                try container.encode(callId, forKey: .call_id)
                try container.encode(output, forKey: .output)
            }
        }
    }

    /// A tool advertised to the model in the responses shape, which keeps the function
    /// fields **flat** (no nested `"function"` object — the key difference from
    /// ``ChatCompletionsBackend.Tool``).
    struct Tool: Encodable {
        /// The tool type; always `"function"`.
        let type = "function"
        /// The tool name.
        let name: String
        /// The natural-language description shown to the model.
        let description: String
        /// The JSON Schema for the tool's arguments.
        let parameters: JSONValue

        /// Flattens an endpoint-neutral ``ToolSpec`` into the responses shape.
        /// - Parameter spec: The tool to advertise.
        init(_ spec: ToolSpec) {
            name = spec.name; description = spec.description; parameters = spec.parameters
        }
    }

    /// The request body for `/v1/responses`.
    struct Request: Encodable {
        /// The target model tag.
        let model: String
        /// The system prompt (sent here rather than as a message).
        let instructions: String
        /// The full conversation as a list of input items.
        let input: [InputItem]
        /// The advertised tools.
        let tools: [Tool]
        /// Whether the server should persist the response; always `false` (non-stateful).
        let store: Bool
        /// Whether to stream; always `false` here.
        let stream: Bool
        /// Optional structured-output configuration; omitted from the JSON when `nil`.
        let text: Text?
    }

    /// The `text` envelope carrying a structured-output `format` spec (responses style).
    struct Text: Encodable {
        /// The format spec.
        let format: Format

        /// Wraps a schema into the `text.format` envelope (named `result`, strict).
        /// - Parameter schema: The JSON Schema the output should match.
        init(_ schema: JSONValue) {
            format = Format(type: "json_schema", name: "result", strict: true, schema: schema)
        }
    }

    /// The JSON-schema format spec inside an ``Text``.
    struct Format: Encodable {
        /// The format type; always `"json_schema"`.
        let type: String
        /// A label for the schema (required by the API).
        let name: String
        /// Whether to enforce the schema strictly.
        let strict: Bool
        /// The JSON Schema itself.
        let schema: JSONValue
    }

    /// One item in the response's heterogeneous `output` array.
    ///
    /// A single struct with optionals decodes every item kind — `reasoning`, `message`,
    /// and `function_call` — discriminated by ``type``. Fields not relevant to a given
    /// kind decode as `nil`.
    struct OutputItem: Decodable {
        /// The item kind: `"reasoning"`, `"message"`, or `"function_call"`.
        let type: String
        /// For a `message` item, its `output_text` content parts.
        let content: [ContentPart]?
        /// For a `reasoning` item, its `summary_text` parts.
        let summary: [SummaryPart]?
        /// For a `function_call` item, the call identifier.
        let call_id: String?
        /// For a `function_call` item, the tool name.
        let name: String?
        /// For a `function_call` item, the arguments as a JSON string.
        let arguments: String?
    }

    /// One content part of a `message` output item.
    struct ContentPart: Decodable {
        /// The part type (for example `"output_text"`).
        let type: String
        /// The text payload, if any.
        let text: String?
    }

    /// One summary part of a `reasoning` output item.
    struct SummaryPart: Decodable {
        /// The part type (for example `"summary_text"`).
        let type: String
        /// The reasoning text, if any.
        let text: String?
    }

    /// The top-level response body for `/v1/responses`.
    struct Response: Decodable {
        /// The response status (for example `"completed"`); informational.
        let status: String?
        /// The ordered output items to interpret.
        let output: [OutputItem]
        /// A populated error object when the request failed at the API level.
        let error: APIError?
    }

    /// An API-level error object inside a ``Response``.
    struct APIError: Decodable {
        /// The human-readable error message, surfaced as ``AgentError/api(_:)``.
        let message: String?
    }
}
