import Foundation

/// ANSI escape codes for terminal styling: dim text, cyan, and reset.
let dim = "\u{001B}[2m", cyan = "\u{001B}[36m", reset = "\u{001B}[0m"

struct AgenticLoop {

    /// Runs the agentic loop for a single user turn against any ``Backend``.
    ///
    /// This is the heart of the agent and is deliberately endpoint-agnostic — it speaks
    /// only to the ``Backend`` protocol and the normalized ``AssistantTurn``. Each
    /// iteration:
    ///
    /// 1. Calls ``Backend/step(tools:responseFormat:)`` to get the model's turn.
    /// 2. Prints any reasoning and native stats (dimmed).
    /// 3. If the turn has no tool calls, prints the final text and returns.
    /// 4. Otherwise runs each requested tool via ``toolDispatch(name:arguments:)``, prints a
    ///    one-line trace, and feeds the results back with ``Backend/addToolResults(_:)``.
    ///
    /// Structured output layers on top: in ``StructuredMode/tool`` mode a `submit_result`
    /// call ends the turn with a validated, schema-shaped answer; in ``StructuredMode/format``
    /// mode the final text is parsed and validated the same way. Either way the base file
    /// tools remain available for gathering information first.
    ///
    /// The loop is bounded by ``maxToolIterations`` to prevent a model that never settles
    /// from spinning forever.
    ///
    /// - Parameters:
    ///   - backend: The conversation-owning backend to drive. The caller is expected to
    ///     have already appended the user's message.
    ///   - structured: The structured-output request, or `nil` for plain free-text mode.
    /// - Throws: Rethrows any ``AgentError`` from ``Backend/step(tools:responseFormat:)``.
    static func run(_ backend: Backend, structured: StructuredOutput?) async throws {
        let tools = toolSpecs + (structured?.mode == .tool ? [submitTool(schema: structured!.schema)] : [])
        let responseFormat: JSONValue? = (structured?.mode == .format) ? structured!.schema : nil

        for _ in 0..<AgentConfig.maxToolIterations {
            let turn = try await backend.step(tools: tools, responseFormat: responseFormat)

            if let reasoning = turn.reasoning, !reasoning.isEmpty {
                print("\(dim)[thinking] \(reasoning)\(reset)")
            }
            if let stats = turn.stats {
                print("\(dim)[\(stats)]\(reset)")
            }

            // tool mode: a submit_result call carries the final, schema-shaped answer.
            if let s = structured, s.mode == .tool,
               let submit = turn.toolCalls.first(where: { $0.name == s.toolName }) {
                reportStructured(submit.arguments, schema: s.schema)
                return
            }

            guard !turn.toolCalls.isEmpty else {            // no tools → final answer
                if let s = structured, s.mode == .format {
                    reportStructured(turn.text, schema: s.schema)
                } else if let s = structured, s.mode == .tool {
                    print("\(dim)[model answered in prose instead of calling \(s.toolName)]\(reset)")
                    if !turn.text.isEmpty { print(turn.text) }
                } else if !turn.text.isEmpty {
                    print(turn.text)
                }
                return
            }

            var results: [ToolResult] = []                  // run every requested (non-submit) tool
            for call in turn.toolCalls where call.name != structured?.toolName {
                let output = toolDispatch(name: call.name, arguments: call.arguments)
                let preview = output.replacingOccurrences(of: "\n", with: " ").prefix(80)
                print("\(cyan)  ↳ \(call.name)(\(call.arguments)) → \(preview)\(reset)")
                results.append(ToolResult(id: call.id, name: call.name, output: output))
            }
            backend.addToolResults(results)                 // feed results back; loop continues
        }
        print("Hit max tool iterations (\(AgentConfig.maxToolIterations)).")
    }

}
