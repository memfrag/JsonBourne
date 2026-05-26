import Foundation

/// The outcome of running one ``ToolInvocation``, ready to feed back to the model.
struct ToolResult {
    /// The originating call's ``ToolInvocation/id``, echoed so the backend can pair the
    /// result with its call.
    let id: String
    /// The tool name that produced this result.
    let name: String
    /// The tool's textual output (or error string).
    let output: String
}
