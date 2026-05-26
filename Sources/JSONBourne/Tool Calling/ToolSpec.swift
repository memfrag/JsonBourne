import Foundation

/// An endpoint-neutral description of a tool the model may call.
///
/// Each backend wraps a `ToolSpec` into its own wire shape: chat/completions and
/// `/api/chat` nest the fields under a `"function"` object, whereas `/v1/responses`
/// keeps them flat. Declaring a tool once here therefore makes it available to every
/// backend simultaneously — see ``toolSpecs``.
struct ToolSpec {
    /// The function name the model uses to call the tool (for example `"read_file"`).
    let name: String
    /// A natural-language description shown to the model; the model's only hint about
    /// what the tool does and when to use it.
    let description: String
    /// A JSON Schema describing the tool's arguments, as a ``JSONValue`` object.
    let parameters: JSONValue
}

/// Builds the JSON Schema fragment for a single string parameter.
/// - Parameter desc: A human-readable description of the parameter.
/// - Returns: A ``JSONValue`` of the form `{"type": "string", "description": …}`.
private func stringProperty(_ desc: String) -> JSONValue {
    .object(["type": .string("string"), "description": .string(desc)])
}

/// Builds a JSON Schema object describing a tool's parameters.
/// - Parameters:
///   - properties: The named parameter schemas (typically built with ``stringProperty(_:)``).
///   - required: The names of the parameters the model must supply.
/// - Returns: A ``JSONValue`` object suitable for ``ToolSpec/parameters``.
private func objectSchema(properties: [String: JSONValue], required: [String]) -> JSONValue {
    .object([
        "type": .string("object"),
        "properties": .object(properties),
        "required": .array(required.map { .string($0) }),
    ])
}

/// The tools advertised to the model on every request.
///
/// Both entries are read-only by design. To add a capability, append a `ToolSpec`
/// here and handle its name in ``toolDispatch(name:arguments:)`` — no backend changes are
/// needed, because each backend maps this same array into its wire format.
let toolSpecs: [ToolSpec] = [
    ToolSpec(name: "read_file",
             description: "Read the UTF-8 text contents of a file at the given path.",
             parameters: objectSchema(
                properties: ["path": stringProperty("Path to the file to read")],
                required: ["path"])),
    ToolSpec(name: "list_dir",
             description: "List the files and subdirectories at a path. Defaults to the current directory.",
             parameters: objectSchema(
                properties: ["path": stringProperty("Directory path to list. Defaults to '.'")],
                required: [])),
]
