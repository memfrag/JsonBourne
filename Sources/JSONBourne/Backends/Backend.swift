import Foundation

/// The contract every endpoint adapter implements.
///
/// A backend owns its conversation state in whatever shape its endpoint needs
/// (a `messages` array, an `input` item list, …) and exposes a normalized, turn-based
/// interface. The agent loop drives a backend with three calls: append the user's
/// message, ``step()`` to get the model's turn, then ``addToolResults(_:)`` if tools
/// were requested — repeating until a turn has no tool calls.
///
/// To add a new endpoint (for example `/api/generate`), write a `final class`
/// conforming to this protocol and register it in `BackendFactory.makeBackend(_:model:)`. Because the
/// protocol is class-bound (`AnyObject`), the loop can hold and mutate one instance
/// across a turn.
protocol Backend: AnyObject {
    
    /// A short human-readable identifier for the endpoint (shown in the REPL banner).
    var label: String { get }

    /// Appends a user message to the conversation state.
    /// - Parameter text: The user's input for this turn.
    func addUserMessage(_ text: String)

    /// Appends the results of executed tool calls to the conversation state.
    /// - Parameter results: One ``ToolResult`` per ``ToolInvocation`` from the last turn.
    func addToolResults(_ results: [ToolResult])

    /// Sends the current conversation to the model and returns its turn.
    ///
    /// Implementations **must** also record the returned turn into their own state
    /// (so any tool calls are present in the history before their results are added).
    ///
    /// - Parameters:
    ///   - tools: The tools to advertise this turn. The loop passes the effective set
    ///     (the base ``toolSpecs`` plus, in `tool` structured mode, a synthetic
    ///     ``submitTool(schema:)``), so backends map these rather than reading globals.
    ///   - responseFormat: When non-`nil`, a JSON Schema the backend attaches via its
    ///     endpoint-specific format field (`format` / `response_format` / `text.format`)
    ///     to request structured output. `nil` leaves the request unconstrained.
    /// - Returns: The model's response as a normalized ``AssistantTurn``.
    /// - Throws: ``AgentError`` on transport or API failures.
    func step(tools: [ToolSpec], responseFormat: JSONValue?) async throws -> AssistantTurn
}
