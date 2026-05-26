import Foundation

/// A single tool call requested by the model, normalized across all backends.
struct ToolInvocation {
    /// The provider-assigned call identifier, used to match the result back to the
    /// call. Empty for backends (such as native `/api/chat`) that do not supply one.
    let id: String
    /// The requested tool name (see ``ToolSpec/name``).
    let name: String
    /// The call arguments as a JSON-encoded string, ready for ``toolDispatch(name:arguments:)``.
    let arguments: String
}
