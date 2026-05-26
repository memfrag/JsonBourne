import Foundation

/// A resolved structured-output request: the chosen ``StructuredMode`` and the schema
/// the final answer should match.
struct StructuredOutput {
    /// The selected path.
    let mode: StructuredMode
    /// The JSON Schema loaded from the user's `--schema` file.
    let schema: JSONValue
    /// The synthetic tool name used by ``StructuredMode/tool`` mode.
    let toolName = "submit_result"
}
