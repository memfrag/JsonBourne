import Foundation

/// One model turn, normalized so the agent loop never sees endpoint-specific wire
/// details.
///
/// Backends translate their own response shape into this common form; the loop in
/// ``runLoop(_:)`` decides what to do based solely on these fields.
struct AssistantTurn {
    /// The assistant's natural-language text. Empty on turns that only request tools.
    let text: String
    /// The model's chain-of-thought, if the endpoint exposed it (`reasoning` on the
    /// OpenAI endpoints, `thinking` on native). Printed dimmed; never resent.
    let reasoning: String?
    /// Tool calls the model wants executed this turn. Empty means this turn is the
    /// final answer.
    let toolCalls: [ToolInvocation]
    /// An optional one-line summary printed by the loop — used by the native backend
    /// to surface token/timing data. OpenAI-compatible backends leave it `nil`.
    let stats: String?
}
