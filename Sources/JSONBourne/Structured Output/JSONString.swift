import Foundation

/// Serializes a ``JSONValue`` back into a compact JSON string.
///
/// Needed because native `/api/chat` returns tool-call arguments as a JSON *object*,
/// whereas the normalized ``ToolInvocation/arguments`` (and ``toolDispatch(name:arguments:)``)
/// speak the OpenAI convention of arguments-as-a-string.
///
/// - Parameter value: The value to serialize.
/// - Returns: The compact JSON text, or `"{}"` if encoding fails.
func jsonString(_ value: JSONValue) -> String {
    guard let data = try? JSONEncoder().encode(value),
          let string = String(data: data, encoding: .utf8) else { return "{}" }
    return string
}
