import Foundation
import ArgumentParser

/// How the agent should produce a schema-shaped final answer.
///
/// `off` is the normal free-text agent. The other two are the two structured-output
/// paths the agent supports; see ``StructuredOutput``.
enum StructuredMode: String, ExpressibleByArgument {
    /// No structured output — the agent answers in free text (default).
    case off
    /// Advertise a synthetic `submit_result` tool whose parameters are the schema and
    /// read its call arguments as the answer. Reliable regardless of constrained
    /// decoding, since it rides the model's tool-calling behavior.
    case tool
    /// Set the endpoint's native format field with the schema. Enforced only when the
    /// serving engine applies constrained decoding (not on the MLX runner).
    case format
}
