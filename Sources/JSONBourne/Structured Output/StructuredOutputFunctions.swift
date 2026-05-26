import Foundation

/// Loads a JSON Schema from a file and decodes it into a ``JSONValue``.
///
/// - Parameter path: Filesystem path to a `.json` schema file.
/// - Returns: The schema as a ``JSONValue``.
/// - Throws: A file or decoding error if the file is missing or not valid JSON.
func loadSchema(path: String) throws -> JSONValue {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    return try JSONDecoder().decode(JSONValue.self, from: data)
}

/// Builds the synthetic tool used by `tool`-mode structured output.
///
/// The tool's `parameters` *are* the caller's schema, so when the model "calls" it the
/// arguments carry the schema-shaped final answer. The description instructs the model
/// to use it instead of replying in prose — the steering that makes this path reliable.
///
/// - Parameter schema: The JSON Schema the final answer must match.
/// - Returns: A ``ToolSpec`` named `submit_result`.
func submitTool(schema: JSONValue) -> ToolSpec {
    ToolSpec(name: "submit_result",
             description: "When you have the final answer you MUST call this tool with it "
                        + "(do not reply in plain text). The arguments must match the required fields.",
             parameters: schema)
}

/// Extracts a JSON value from model output, tolerating Markdown code fences.
///
/// LLMs often wrap JSON in ` ```json … ``` `; this strips such fences (and
/// surrounding whitespace) before decoding. Used for both the `format`-mode final text
/// and the (already-clean) `tool`-mode arguments.
///
/// - Parameter text: Raw model output that should contain a JSON value.
/// - Returns: The decoded ``JSONValue``, or `nil` if nothing parseable was found.
func extractJSON(from text: String) -> JSONValue? {
    var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("```") {
        // Drop the opening fence (and an optional language tag) and the closing fence.
        if let firstNewline = s.firstIndex(of: "\n") { s = String(s[s.index(after: firstNewline)...]) }
        if let fenceRange = s.range(of: "```", options: .backwards) { s = String(s[..<fenceRange.lowerBound]) }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard let data = s.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(JSONValue.self, from: data)
}

/// Pretty-prints a ``JSONValue`` with sorted keys and two-space indentation.
/// - Parameter value: The value to format.
/// - Returns: The formatted JSON text (falls back to ``jsonString(_:)`` on failure).
func prettyJSON(_ value: JSONValue) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    guard let data = try? encoder.encode(value),
          let string = String(data: data, encoding: .utf8) else { return jsonString(value) }
    return string
}

/// Performs a **shallow** check of a value against a JSON Schema object.
///
/// Verifies the value is an object, that every name in the schema's `required` array is
/// present, and that each declared property has roughly the right JSON type
/// (`integer`/`number` both accept ``JSONValue/number(_:)``). It does **not** recurse
/// into nested objects or validate formats — just enough to make the difference between
/// enforced and unenforced structured output visible.
///
/// - Parameters:
///   - value: The model's output, already decoded.
///   - schema: The JSON Schema to check against.
/// - Returns: A list of human-readable problems; empty means it passed the shallow check.
func validate(_ value: JSONValue, against schema: JSONValue) -> [String] {
    guard case let .object(obj) = value else { return ["output is not a JSON object"] }
    guard case let .object(schemaObj) = schema else { return [] }
    var problems: [String] = []

    if case let .array(required)? = schemaObj["required"] {
        for case let .string(key) in required where obj[key] == nil {
            problems.append("missing required key '\(key)'")
        }
    }

    if case let .object(properties)? = schemaObj["properties"] {
        for (key, propSchema) in properties {
            guard let actual = obj[key],
                  case let .object(propObj) = propSchema,
                  case let .string(expected)? = propObj["type"] else { continue }
            if !typeMatches(actual, expected) {
                problems.append("key '\(key)' should be \(expected)")
            }
        }
    }
    return problems
}

/// Whether a decoded ``JSONValue`` matches a JSON Schema `type` string.
private func typeMatches(_ value: JSONValue, _ type: String) -> Bool {
    switch type {
    case "string":
        if case .string = value {
            return true
        }
    case "number", "integer":
        if case .number = value {
            return true
        }
    case "boolean":
        if case .bool = value {
            return true
        }
    case "object":
        if case .object = value {
            return true
        }
    case "array":
        if case .array = value {
            return true
        }
    case "null":
        if case .null = value {
            return true
        }
    default:
        return true   // unknown/unsupported type → don't flag
    }
    return false
}

/// Parses, pretty-prints, and shallowly validates a structured-output result.
///
/// Used by both structured modes: the `tool`-mode call arguments and the `format`-mode
/// final text both pass through here. Prints the formatted JSON followed by a dimmed
/// `✓ valid against schema` or `✗ schema issues: …` line — the visible difference
/// between enforced and unenforced structured output.
///
/// - Parameters:
///   - rawText: The raw output (clean JSON in tool mode; possibly fenced in format mode).
///   - schema: The schema to validate against.
func reportStructured(_ rawText: String, schema: JSONValue) {
    guard let value = extractJSON(from: rawText) else {
        print("⚠︎ could not parse JSON from output:")
        print(rawText)
        return
    }
    print(prettyJSON(value))
    let problems = validate(value, against: schema)
    if problems.isEmpty {
        print("\(dim)✓ valid against schema\(reset)")
    } else {
        print("\(dim)✗ schema issues: \(problems.joined(separator: "; "))\(reset)")
    }
}
