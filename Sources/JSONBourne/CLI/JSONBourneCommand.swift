import ArgumentParser
import Foundation

/// The command-line entry point.
///
/// Parses arguments via `swift-argument-parser`, selects a ``Backend``, and either
/// runs a single task (when a prompt is supplied) or starts an interactive REPL.
@main
struct JSONBourneCommand: AsyncParsableCommand {
    
    /// Command metadata used to generate `--help`.
    static let configuration = CommandConfiguration(
        abstract: "A tiny agentic loop over a local Ollama model with read-only filesystem tools.",
        discussion: "Pass a PROMPT to run a single task and exit; omit it for an interactive REPL."
    )

    /// Which endpoint adapter to use: `chat`, `responses`, or `native`.
    ///
    /// Defaults to the `AGENT_BACKEND` environment variable when set, otherwise
    /// `"chat"`. Accepted via `-b`/`--backend`. Resolved by ``BackendFactory/makeBackend(_:model:)``.
    @Option(name: .shortAndLong, help: "Endpoint backend: chat, responses, or native.")
    var backend: String = ProcessInfo.processInfo.environment["AGENT_BACKEND"] ?? "chat"

    /// Which model to target; the selected ``LLM``'s ``LLM/tag`` is sent in requests.
    @Option(name: .shortAndLong, help: "Model to use (Ollama tag, e.g. qwen3.5:9b-mlx).")
    var model: LLM = LLM.Qwen3_5._9b_mlx

    /// Structured-output mode: `off` (default), `tool`, or `format`. See ``StructuredMode``.
    @Option(help: "Structured output: off, tool, or format.")
    var structured: StructuredMode = .off

    /// Path to a JSON Schema file the final answer should match.
    ///
    /// Required whenever ``structured`` is not `off`; ignored otherwise.
    @Option(help: "Path to a JSON Schema file (required when --structured is not off).")
    var schema: String?

    /// The prompt words for single-task mode; if empty, the REPL starts instead.
    ///
    /// Captured as a trailing list so an unquoted multi-word prompt is joined with
    /// spaces (a quoted prompt arrives as one element).
    @Argument(help: "Prompt for single-task mode. Omit to start an interactive REPL.")
    var prompt: [String] = []

    /// Resolves the backend, loads any structured-output schema, and runs either a
    /// single task or the REPL loop.
    ///
    /// In single-task mode the prompt is sent once and the program exits. In REPL mode
    /// it reads lines until an empty line, `/exit`, or EOF; conversation history
    /// persists across turns because the same ``Backend`` instance is reused.
    ///
    /// - Throws: `ValidationError` for an unknown backend or a missing/unreadable
    ///   `--schema` (printed with usage, exit code `EX_USAGE`); other errors propagate
    ///   from ``AgenticLoop/run(_:structured:)``.
    func run() async throws {

        guard let agent = BackendFactory.makeBackend(backend, model: model.tag) else {
            throw ValidationError("Unknown backend '\(backend)'. Options: chat, responses, native")
        }

        var structuredOutput: StructuredOutput?
        if structured != .off {
            guard let schemaPath = schema else {
                throw ValidationError("--schema <file.json> is required when --structured is '\(structured.rawValue)'")
            }
            do {
                structuredOutput = StructuredOutput(mode: structured, schema: try loadSchema(path: schemaPath))
            } catch {
                throw ValidationError("Could not load schema from '\(schemaPath)': \(error.localizedDescription)")
            }
        }

        if !prompt.isEmpty {
            agent.addUserMessage(prompt.joined(separator: " "))
            try await AgenticLoop.run(agent, structured: structuredOutput)
        } else {
            let mode = structured == .off ? "" : " structured=\(structured.rawValue)"
            print("Agent REPL [\(agent.label)]\(mode) — \(model.tag). Empty line or /exit to quit.")
            while true {
                print("\n> ", terminator: "")
                guard let line = readLine(), line != "/exit", !line.isEmpty else {
                    break
                }
                agent.addUserMessage(line)
                do {
                    try await AgenticLoop.run(agent, structured: structuredOutput)
                } catch {
                    print("Error: \(error)")
                }
            }
            print("Bye.")
        }
    }
}
