import Foundation

// MARK: - JSONValue (dynamic tool-parameter schemas)

/// A minimal recursive representation of an arbitrary JSON value.
///
/// Used to express tool-parameter JSON Schemas (see ``ToolSpec/parameters``) without
/// defining a concrete `Codable` struct for every tool, and to hold the JSON-object
/// arguments returned by the native `/api/chat` endpoint. The `indirect` keyword
/// allows the `object` and `array` cases to nest values of the same type.
///
/// - Note: The custom ``init(from:)`` probes types in a deliberate order (`null`,
///   then `bool` before `number`) because Foundation's decoder can otherwise coerce
///   `true`/`false` into a number.
indirect enum JSONValue: Codable {
    /// A JSON string.
    case string(String)
    /// A JSON number, stored as a `Double`.
    case number(Double)
    /// A JSON boolean.
    case bool(Bool)
    /// A JSON object: an unordered map of string keys to values.
    case object([String: JSONValue])
    /// A JSON array of values.
    case array([JSONValue])
    /// JSON `null`.
    case null

    /// Decodes a single JSON value by trying each concrete type in turn.
    /// - Parameter decoder: The decoder to read from.
    /// - Throws: `DecodingError.dataCorrupted` if the value matches none of the cases.
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON") }
    }

    /// Encodes the wrapped value into its natural JSON representation.
    /// - Parameter encoder: The encoder to write to.
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b):   try c.encode(b)
        case .object(let o): try c.encode(o)
        case .array(let a):  try c.encode(a)
        case .null:          try c.encodeNil()
        }
    }
}
