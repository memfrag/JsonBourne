import Foundation

/// Decodes a tool call's arguments and routes it to the matching tool function.
///
/// This is the single point where the agent actually *executes* anything — and so it
/// is the program's entire trust boundary. The model can only *request* a tool here;
/// what runs (and how it is sandboxed) is decided entirely by this function.
///
/// - Parameters:
///   - name: The tool name the model requested (matched against ``toolSpecs``).
///   - arguments: The call arguments as a JSON-encoded **string** (the OpenAI
///     convention the loop normalizes on; see ``jsonString(_:)`` for the native case).
/// - Returns: The tool's textual result, or an `"Error …"` string for an unknown tool
///   or missing argument. Always returns text, never throws, so any failure flows back
///   to the model as a normal tool result.
func toolDispatch(name: String, arguments: String) -> String {
    let parsed = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] ?? [:]
    switch name {
    case "read_file":
        guard let path = parsed["path"] as? String else { return "Error: missing 'path' argument" }
        return readFile(path)
    case "list_dir":
        return listDir((parsed["path"] as? String) ?? ".")
    default:
        return "Error: unknown tool '\(name)'"
    }
}
