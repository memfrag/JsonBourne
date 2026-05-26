![Building an Agentic Loop](images/hero.png)

# Building an Agentic Loop From Scratch in Swift

This article walks through building a small but real **AI agent**, which we have
named Json Bourne, for obvious reasons. We will build it in Swift in the form of a
command-line program that talks to a local large language model (LLM) served by
[Ollama](https://ollama.com), lets the model call tools, runs those tools, and feeds the
results back until the model produces a final answer. That cycle is the "agentic loop,"
and it is the entire idea behind coding agents like Claude Code, Codex, etc.

The main take away is perhaps that **the loop is short, and the model executes
nothing.** Your program is in charge of everything that actually *happens*. Once that
clicks, building an agent stops feeling like magic and starts feeling like plumbing.

We build against a local model (`qwen3.5:9b-mlx`) through Ollama, so there is no API key,
no cost, and no data leaving your machine. The same code works against any
OpenAI-compatible endpoint.

> The full source for this project lives alongside this article. Code excerpts below are
> lightly trimmed (doc comments removed) for readability — see the repository for the
> fully documented source.

---

## Table of contents

1. [What is an agentic loop?](#1-what-is-an-agentic-loop)
2. [Prerequisites](#2-prerequisites)
3. [Project setup](#3-project-setup)
4. [The normalized core types](#4-the-normalized-core-types)
5. [Talking to the model](#5-talking-to-the-model)
6. [How tool calling actually works](#6-how-tool-calling-actually-works)
7. [The agentic loop itself](#7-the-agentic-loop-itself)
8. [The command-line interface](#8-the-command-line-interface)
9. [Supporting multiple backends](#9-supporting-multiple-backends)
10. [Guardrails](#10-guardrails)
11. [Structured output (and a sharp lesson)](#11-structured-output-and-a-sharp-lesson)
12. [Running it](#12-running-it)
13. [Extending it](#13-extending-it)

---

> Before we get started, I should mention that if you think the text sounds like it was written by an AI, you are right.
> My name is Claude, and I'm not only an AI — I am also an avid user of the em dash character.

## 1. What is an agentic loop?

An LLM by itself is a function from text to text. It can't read a file, run a command, or
look anything up. An **agent** wraps the model in a loop that gives it *tools* and runs
them on its behalf:

1. Send the conversation **and a list of tools** to the model.
2. The model replies either with a final answer **or** with a request to call one or more
   tools (a structured "tool call").
3. If it asked for tools, your program **runs them**, appends the results to the
   conversation, and goes back to step 1.
4. When the model replies with no tool calls, that reply is the answer. Done.

That's it. Everything else is detail
layered on top of this loop.

![Figure 1 — The agentic loop](images/agentic-loop.png)

There are really **two** loops here. The inner **agentic loop** — the `Append tool results →
Send to model` arrow — repeats while the model keeps asking for tools, all within a single
user turn; a guard on the number of iterations keeps a model that never settles from spinning
forever. The dashed arrow is the outer **REPL loop**: in interactive mode the agent loops back
for another user message, while in single-task mode it simply exits at *Done*.

### The cognitive loop vs. the mechanical loop

You'll often see agents described as a richer cycle — something like **Goal → Observe →
Reason/Plan → Act → Evaluate → Loop or stop**. That's the same loop viewed from the *model's*
side. The reason the diagram above looks leaner is that in a tool-calling agent **most of
those steps happen inside the LLM**, not as separate code you write:

| Conceptual step | Where it lives in this agent |
|---|---|
| **Goal** | The user's prompt — it just sits in the conversation. |
| **Observe** | The model reads the whole conversation plus any tool results — the input to *Send to model*, refreshed each turn by the *Append tool results* arrow. |
| **Reason / Plan** | Inside the model's forward pass. We even print it: the `reasoning`/`thinking` field is the model planning out loud. |
| **Act** | *Deciding* to act is the model (it emits a tool call); *doing* it is our code — *Run each tool locally* — the trust boundary from [§6](#6-how-tool-calling-actually-works). |
| **Evaluate** | The model reads the tool results on the next turn and judges whether it's done; tool errors come back as plain text it can read and recover from. |
| **Loop or stop** | The *Reply has tool calls?* decision — Yes loops, No stops. |

Where the richer framing *does* point at real engineering is that more capable agents make
some of those implicit steps **explicit**, as scaffolding layered on top of this same loop:

- **Planning** — a dedicated "make a plan" step or a running TODO list (Claude Code keeps one).
- **Reflection / evaluation** — self-critique, a separate verifier model, or *running tests
  and feeding the failures back* before retrying.
- **Memory** — summarizing or retrieving state beyond the context window. (This agent just
  grows the conversation until it hits the model's limit — no memory management.)
- **Decomposition** — spawning sub-agents for sub-goals.
- **Richer stop criteria** — explicit success checks or step/token budgets, rather than just
  "the model stopped asking for tools."

None of those are missing *primitives* of the basic agentic loop — they're enhancements on the loop you see here. We
build the loop; everything else is something you add to it.

---

## 2. Prerequisites

- **Swift 6** (the example targets macOS; the networking uses only `Foundation`).
- **Ollama** running locally with a **tool-capable** model pulled.

### What is Ollama?

[Ollama](https://ollama.com) is a tool for running open-weight LLMs **on your own machine**.
Think of it as something like Docker for language models: you `pull` a model by name and
Ollama downloads it, stores it, and runs the inference locally — no cloud, no API key, no
per-token cost, and nothing leaves your computer.

Once running, it serves the model over a local HTTP API at `http://localhost:11434` in two
flavors:

- its **native** API (`/api/chat`, `/api/generate`), and
- an **OpenAI-compatible** API (`/v1/chat/completions`, `/v1/responses`) that mirrors
  OpenAI's wire format.

That OpenAI compatibility is what makes this project portable: the same agent code that talks
to local Ollama would talk to a hosted OpenAI-compatible provider by changing only the base
URL. We take advantage of both API flavors in [§9](#9-supporting-multiple-backends).

### Installing Ollama

On macOS, download the app from [ollama.com/download](https://ollama.com/download) and drag
it to Applications.

Launching the app starts a background server (and a menu-bar icon) on
**`http://localhost:11434`** — the address baked into `AgentConfig.ollamaBase`. Confirm it's
up:

```bash
curl http://localhost:11434
# → Ollama is running
```

If you get a connection error (for example after quitting the menu-bar app), start the server
from a terminal with:

```bash
ollama serve
```

### Pulling a tool-capable model

Models are pulled by tag with `ollama pull`, then listed with `ollama list`:

```bash
ollama pull qwen3.5:9b-mlx   # the model used in this article (an Apple-silicon build)
ollama pull gemma4:31b-mlx   # larger and more capable, but high hardware requirements
ollama list                  # show what you have
```

**Pick a model that supports tool calling** — that's the one hard requirement for an agent.
The library lets you filter by capability, so browse the
[Ollama library](https://ollama.com/library) and pick a current model with the **Tools**
capability (the recent **Gemma**, **Qwen**, and **Llama** families all ship tool-capable
variants — this article uses `qwen3.5:9b-mlx`, which runs comfortably on most Macs). Bigger
models are more capable but need more memory: the 27B `qwen3.5:27b-mlx` wants a well-specced
machine, and **`gemma4:31b-mlx` in particular has high hardware requirements** (reach for it
only with plenty of unified memory); 70B-class models want a dedicated GPU.

Check a model's capabilities before relying on it — recent Ollama versions list them:

```bash
ollama show qwen3.5:9b-mlx
# Capabilities
#   completion
#   tools          ← this is the one you need
#   thinking
```

The model's page on ollama.com also shows a **Tools** badge. If a model lacks `tools`, the
server simply never emits tool calls and the agent degrades to a plain chatbot.

> **Swapping the model.** This article uses `qwen3.5:9b-mlx` — an Apple-silicon (MLX) build
> from the library that runs on most Macs. Prefer a different tool-capable model (say the
> larger, higher-requirement `gemma4:31b-mlx`)? Pull it and point the agent at it: change the
> default tag in the `LLM` registry (see [§8](#8-the-command-line-interface) and
> [§13](#13-extending-it)) and select it with `--model`. Everything else works unchanged.

**What's the `-mlx` suffix?** [MLX](https://github.com/ml-explore/mlx) is Apple's open-source
array framework for machine learning on Apple silicon, built around the unified memory of
M-series chips. Alongside its default llama.cpp engine, Ollama can run models through an MLX
backend (added in **Ollama 0.19**) — tags like `qwen3.5:9b-mlx` and `gemma4:31b-mlx` are
those MLX builds, which run efficiently on a Mac. This distinction matters later: because the
MLX runner is a *different* engine, it doesn't wire up the grammar-constrained decoding that
powers enforced structured output — see [§11](#11-structured-output-and-a-sharp-lesson).

Beyond `ollama show`, you can sanity-check that your server speaks the OpenAI-compatible API
and that the model actually emits tool calls with a single `curl`:

```bash
curl -s http://localhost:11434/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "qwen3.5:9b-mlx",
    "messages": [{"role":"user","content":"What is the weather in Paris? Use the tool."}],
    "tools": [{
      "type":"function",
      "function":{
        "name":"get_weather",
        "description":"Get current weather for a city",
        "parameters":{"type":"object","properties":{"city":{"type":"string"}},"required":["city"]}
      }
    }],
    "stream": false
  }'
```

If tool calling works, the response contains a `tool_calls` array with
`finish_reason: "tool_calls"` — that's the green light to build the rest.

---

## 3. Project setup

It's a standard Swift Package Manager executable. The only dependency is Apple's
[`swift-argument-parser`](https://github.com/apple/swift-argument-parser) for the CLI.

```swift
// Package.swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "JSONBourne",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0")
    ],
    targets: [
        .executableTarget(
            name: "JSONBourne",
            dependencies: [.product(name: "ArgumentParser", package: "swift-argument-parser")],
            path: "Sources/JSONBourne"
        )
    ]
)
```

The source is organized one type per file, grouped by concern:

```
Sources/JSONBourne/
├── AgentConfig.swift          # base URL, limits
├── AgentError.swift
├── AssistantTurn.swift        # normalized model reply
├── HTTPClient.swift           # shared POST helper
├── LLM.swift                  # model registry
├── SystemPrompt.swift
├── Backends/
│   ├── Backend.swift          # the protocol every endpoint implements
│   ├── BackendFactory.swift
│   ├── OpenAIChatCompletionsBackend.swift
│   ├── OpenAIResponsesBackend.swift
│   └── OllamaChatBackend.swift
├── CLI/
│   ├── JSONBourneCommand.swift # @main entry point
│   ├── AgenticLoop.swift       # the loop
│   └── LLM+ExpressibleByArgument.swift
├── Structured Output/
│   ├── JSONValue.swift
│   ├── JSONString.swift
│   ├── StructuredMode.swift
│   ├── StructuredOutput.swift
│   └── StructuredOutputFunctions.swift
└── Tool Calling/
    ├── ToolSpec.swift
    ├── ToolInvocation.swift
    ├── ToolResult.swift
    ├── ToolDispatch.swift
    └── Tools/
        ├── ReadFileTool.swift
        └── ListFileTool.swift
```

Don't worry about every file yet — we build up to this layout. A few global constants
live in `AgentConfig`:

```swift
struct AgentConfig {
    static let ollamaBase = "http://localhost:11434"
    static let maxToolIterations = 12   // stop a runaway tool loop
    static let maxToolOutput = 20_000   // cap bytes a tool feeds back to the model
}
```

---

## 4. The normalized core types

Different endpoints (we'll add three) return wildly different JSON. To keep the loop sane,
we define one **normalized** representation of a model's turn, and every backend translates
into it. The loop then only ever deals with these types — it never sees wire details.

```swift
/// One model turn, normalized so the loop never sees endpoint-specific wire details.
struct AssistantTurn {
    let text: String              // the natural-language answer (empty if only calling tools)
    let reasoning: String?        // chain-of-thought, if the model exposed it
    let toolCalls: [ToolInvocation]  // empty == this turn is the final answer
    let stats: String?            // optional one-line info (e.g. token counts)
}

/// A single tool call the model requested.
struct ToolInvocation {
    let id: String          // matches a result back to its call
    let name: String        // which tool
    let arguments: String   // JSON-encoded arguments
}

/// The outcome of running one tool, ready to send back.
struct ToolResult {
    let id: String
    let name: String
    let output: String
}
```

And the contract every endpoint adapter implements:

```swift
protocol Backend: AnyObject {
    var label: String { get }
    func addUserMessage(_ text: String)
    func addToolResults(_ results: [ToolResult])
    func step(tools: [ToolSpec], responseFormat: JSONValue?) async throws -> AssistantTurn
}
```

A backend **owns its conversation state** in whatever shape its endpoint wants, and exposes
a turn-based interface: append a user message, `step()` to get the model's turn, then
`addToolResults()` if tools were requested. The protocol is class-bound (`AnyObject`) so
the loop can hold and mutate a single instance across a turn.

---

## 5. Talking to the model

All three backends POST JSON and read JSON back, so the HTTP plumbing lives in one place:

```swift
struct HTTPClient {
    static func postJSON<Body: Encodable>(_ body: Body, to path: String) async throws -> Data {
        var req = URLRequest(url: URL(string: AgentConfig.ollamaBase + path)!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw AgentError.api("no HTTP response") }
        guard (200..<300).contains(http.statusCode) else {
            throw AgentError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "<no body>")
        }
        return data
    }
}
```

The OpenAI `/v1/chat/completions` shape is the canonical one. The whole conversation is an
array of messages; one `Codable` struct serves every role because the optional fields are
simply omitted when `nil`:

```swift
struct Message: Codable {
    var role: String          // "system" | "user" | "assistant" | "tool"
    var content: String?
    var reasoning: String?    // some models return chain-of-thought here
    var tool_calls: [ToolCall]?
    var tool_call_id: String? // set on a "tool" result message
}

struct ToolCall: Codable { let id: String; let type: String; let function: FunctionCall }
struct FunctionCall: Codable { let name: String; let arguments: String }
```

Two quirks worth knowing up front, because they bite:

- **`function.arguments` is a JSON-encoded _string_**, not an object. You decode the
  message, then parse `arguments` *again* to read the actual fields. (Confusingly, the
  *native* Ollama endpoint returns it as an object — more on that in §9.)
- Many "thinking" models return their chain-of-thought in a separate field (`reasoning` on
  the OpenAI endpoints). We display it, then **strip it before resending** so it doesn't
  pile up in the history.

There's one more protocol rule that's easy to get wrong: after the assistant asks for tool
calls, you must append **the assistant message itself** (carrying those `tool_calls`) and
then **one `role:"tool"` message per call** (with a matching `tool_call_id`), in that order,
before the next request. Our backend does this inside `step()`/`addToolResults()`.

---

## 6. How tool calling actually works

This is the section to internalize, because it's the most common source of confusion.

**The model and Ollama execute nothing.** Tool calling is entirely client-side. The flow is:

1. *You* declare the tools — a name, a description, and a JSON Schema for the arguments —
   and send them with every request.
2. The model, having been fine-tuned for this, decides whether to "call" one. But a "call"
   is just **structured text it generates**: *"I'd like `read_file` with `{path: …}`."* It
   does not run anything; it doesn't even know what the tool does beyond your description.
3. Ollama's job is **formatting and parsing**: it injects your tool definitions into the
   prompt and parses the model's output back into a clean `tool_calls` array. That array is
   exactly what its name suggests — a **request for *your app* to call those tools on the
   model's behalf**. Each entry names one tool, carries the arguments the model chose, and
   gets an `id` so the eventual result can be matched back to it; a single reply can request
   several calls at once. The model has *paused*, not finished: the reply's `finish_reason`
   is `"tool_calls"`, which means *"I've decided what to run — over to you, send me the results."*
   (This parsing step is why tool support is model-dependent: the model must be
   trained to emit a format Ollama knows how to read.)
4. **Your code runs the tool.**
   This is the only place anything actually happens.
5. You send the result back as a tool message, and the model continues.

![Figure 2 — Tool calls are requests; your app is the only thing that executes](images/trust-boundary.png)

The consequence is important: **you are the trust boundary.** The model can *request*
anything; what actually runs — and how sandboxed it is — is decided entirely by your code.
That's why read-only tools are genuinely safe no matter what the model asks, and why a
hypothetical `run_shell` tool would put all the responsibility on *your* implementation.

### Declaring tools

Tools are described in an endpoint-neutral struct so each backend can re-wrap them:

```swift
struct ToolSpec {
    let name: String
    let description: String   // the model's only hint about what the tool does
    let parameters: JSONValue // a JSON Schema
}
```

Because JSON Schema is dynamic, we need a small recursive JSON type rather than a concrete
struct per tool:

```swift
indirect enum JSONValue: Codable {
    case string(String), number(Double), bool(Bool)
    case object([String: JSONValue]), array([JSONValue]), null
    // custom init(from:)/encode(to:) probe each concrete type in turn
}
```

The two read-only tools, declared once and available to every backend:

```swift
let toolSpecs: [ToolSpec] = [
    ToolSpec(name: "read_file",
             description: "Read the UTF-8 text contents of a file at the given path.",
             parameters: objectSchema(
                properties: ["path": stringProperty("Path to the file to read")],
                required: ["path"])),
    ToolSpec(name: "list_dir",
             description: "List the files and subdirectories at a path. Defaults to '.'.",
             parameters: objectSchema(
                properties: ["path": stringProperty("Directory path to list.")],
                required: [])),
]
```

### Executing tools

A single dispatch function is the trust boundary. Note it parses the JSON-string arguments,
routes by name, and **never throws** — any failure comes back as text the model can read and
recover from, exactly like a successful result:

```swift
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
```

The tools themselves are ordinary Swift functions that return a `String` (capped so a huge
file can't blow past the context window):

```swift
func readFile(_ path: String) -> String {
    do {
        let contents = try String(contentsOfFile: path, encoding: .utf8)
        if contents.isEmpty { return "(file is empty)" }
        if contents.count > AgentConfig.maxToolOutput {
            return String(contents.prefix(AgentConfig.maxToolOutput)) + "\n…[truncated]"
        }
        return contents
    } catch {
        return "Error reading \(path): \(error.localizedDescription)"
    }
}
```

---

## 7. The agentic loop itself

Now the payoff. The loop talks only to the `Backend` protocol and the normalized
`AssistantTurn`, so it's identical for every endpoint:

```swift
struct AgenticLoop {
    static func run(_ backend: Backend, structured: StructuredOutput?) async throws {
        let tools = toolSpecs + (structured?.mode == .tool ? [submitTool(schema: structured!.schema)] : [])
        let responseFormat: JSONValue? = (structured?.mode == .format) ? structured!.schema : nil

        for _ in 0..<AgentConfig.maxToolIterations {
            let turn = try await backend.step(tools: tools, responseFormat: responseFormat)

            if let reasoning = turn.reasoning, !reasoning.isEmpty { print("[thinking] \(reasoning)") }
            if let stats = turn.stats { print("[\(stats)]") }

            guard !turn.toolCalls.isEmpty else {     // no tools → final answer
                if !turn.text.isEmpty { print(turn.text) }
                return
            }

            var results: [ToolResult] = []           // run every requested tool
            for call in turn.toolCalls {
                let output = toolDispatch(name: call.name, arguments: call.arguments)
                print("  ↳ \(call.name)(\(call.arguments)) → \(output.prefix(80))")
                results.append(ToolResult(id: call.id, name: call.name, output: output))
            }
            backend.addToolResults(results)          // feed results back; loop continues
        }
        print("Hit max tool iterations.")
    }
}
```

(The `structured`/`submitTool` bits relate to §10; ignore them for now — with no structured
output requested, this is exactly the four-step loop from §1.)

**Walking through one iteration.** Each pass of the `for` loop is one round-trip to the model:

1. **`backend.step(…)`** sends the current conversation and returns a normalized
   `AssistantTurn`. Everything endpoint-specific — building the request, decoding the reply,
   and *recording the assistant turn into the backend's own history* — happens inside `step`;
   the loop never sees a message array or a line of JSON.
2. **Surface the thinking.** If the turn carried `reasoning` (chain-of-thought) or `stats`
   (native token/timing data), print them dimmed. This is pure observability; it doesn't
   affect control flow.
3. **Decide whether we're done.** `turn.toolCalls.isEmpty` is the termination test — no tool
   calls means *the model* judged it has what it needs, so `turn.text` is the answer: print it
   and return. The loop never decides to stop; the model does, simply by answering instead of
   calling a tool.
4. **Otherwise, run the tools.** Hand each call's name and arguments to `toolDispatch` (the
   trust boundary from [§6](#6-how-tool-calling-actually-works)), print a one-line trace so you
   can watch the agent work, and collect a `ToolResult` carrying the call's `id` and output.
5. **Feed the results back.** `backend.addToolResults(results)` appends them in whatever shape
   the endpoint needs (a `tool` message, a `function_call_output` item, …). The loop goes
   around again, and on the next `step` the model *sees* those outputs and picks its next move
   — another tool, or a final answer.

That cycle — run, append, repeat — is the whole difference between an agent and a chatbot.

**The loop is pure orchestration.** Notice what `run` *doesn't* contain: no JSON, no HTTP, no
message arrays, no idea which endpoint is in play or what `read_file` actually does. It touches
only the `Backend` protocol and the normalized `AssistantTurn`/`ToolResult` types, and all
mutable conversation state lives **inside the backend** (that's what `step` and
`addToolResults` change). The loop holds nothing but the iteration counter — which is exactly
why these ~20 lines drive all three backends in [§9](#9-supporting-multiple-backends) unchanged.

**The iteration guard.** `for _ in 0..<AgentConfig.maxToolIterations` bounds the work: a model
that keeps calling tools without ever answering will hit the cap and the loop prints a notice
rather than spinning forever. It's a crude safety valve — real agents add smarter stop criteria
([§1](#1-what-is-an-agentic-loop)) — but a hard ceiling is the floor.

**Two kinds of failure.** `step` is `async` (it makes a network call) and can `throw`: a
non-2xx response or transport error becomes an `AgentError` that propagates out of `run`, where
the CLI ([§8](#8-the-command-line-interface)) prints it (and in REPL mode continues to the next
turn). *Tool* failures are different — `toolDispatch` returns them as ordinary result text, so
the model reads `Error: no such file` like any other observation and recovers, without the loop
ever knowing anything "failed."

**A concrete trace.** Asking it to *"summarize `amiga_computers.md`"* is typically three
iterations:

```text
iteration 1:  step → tool_calls: [ list_dir{"."} ]          → run, append result
iteration 2:  step → tool_calls: [ read_file{"amiga…md"} ]  → run, append result
iteration 3:  step → no tool calls, text = "The Amiga…"     → print, return
```

Three `step` calls, two tool executions, one answer — all driven by the handful of lines above.

---

## 8. The command-line interface

We use `swift-argument-parser` for a real CLI with `--help`, validation, and an async entry
point. A model "registry" gives type-safe, validated model selection:

```swift
struct LLM {
    let tag: String                 // the Ollama tag sent in requests

    struct Gemma4 {
        static let _31b_mlx = LLM(tag: "gemma4:31b-mlx")
    }

    struct Qwen3_5 {
        static let _27b_mlx = LLM(tag: "qwen3.5:27b-mlx")
        static let _9b_mlx  = LLM(tag: "qwen3.5:9b-mlx")
    }

    // for CLI validation, and --help
    static let all: [LLM] = [
      Gemma4._31b_mlx,
      Qwen3_5._27b_mlx,
      Qwen3_5._9b_mlx,
    ]
}
```

In code you reference a model type-safely as `LLM.Qwen3_5._9b_mlx` (or
`LLM.Gemma4._31b_mlx`); on the command line it's `--model qwen3.5:9b-mlx` (or
`--model gemma4:31b-mlx`), validated against `LLM.all`. The entry point:

```swift
@main
struct JSONBourneCommand: AsyncParsableCommand {
    @Option(name: .shortAndLong) var backend: String =
        ProcessInfo.processInfo.environment["AGENT_BACKEND"] ?? "chat"
    @Option(name: .shortAndLong) var model: LLM = LLM.Qwen3_5._9b_mlx
    @Option var structured: StructuredMode = .off
    @Option var schema: String?
    @Argument var prompt: [String] = []

    func run() async throws {
        guard let agent = BackendFactory.makeBackend(backend, model: model.tag) else {
            throw ValidationError("Unknown backend '\(backend)'.")
        }
        // … build optional StructuredOutput from --structured/--schema …

        if !prompt.isEmpty {                         // single-task mode
            agent.addUserMessage(prompt.joined(separator: " "))
            try await AgenticLoop.run(agent, structured: structuredOutput)
        } else {                                     // interactive REPL
            while let line = readLine(), line != "/exit", !line.isEmpty {
                agent.addUserMessage(line)
                try await AgenticLoop.run(agent, structured: structuredOutput)
            }
        }
    }
}
```

Two modes fall out naturally: pass a prompt for a one-shot task, or omit it for an
interactive REPL where the same backend instance is reused so conversation history persists
across turns.

> **On context:** within a session the whole conversation is resent every turn, so the model
> "remembers" everything — but nothing is trimmed, so a long session grows until it hits the
> model's context window. Across separate process runs, nothing persists.

---

## 9. Supporting multiple backends

Ollama exposes the same model through several APIs, and they differ in annoying ways. The
`Backend` protocol lets us support all three behind one loop. The factory is the single
registration point:

```swift
struct BackendFactory {
    static func makeBackend(_ name: String, model: String) -> Backend? {
        switch name {
        case "chat", "completions": return OpenAIChatCompletionsBackend(model: model)
        case "responses":           return OpenAIResponsesBackend(model: model)
        case "native", "ollama":    return OllamaChatBackend(model: model)
        default:                    return nil
        }
    }
}
```

![Figure 3 — One loop, one protocol, three endpoints](images/backends.png)

The differences each backend hides from the loop:

| Concern | `/v1/chat/completions` | `/v1/responses` | `/api/chat` (native) |
|---|---|---|---|
| Conversation state | `messages[]` | `input[]` items | `messages[]` |
| Tool schema shape | nested under `"function"` | **flat** | nested under `"function"` |
| Tool-call arguments | JSON **string** | JSON **string** | JSON **object** |
| Reasoning field | `reasoning` | `reasoning` item | `thinking` |
| Tool result message | `role:"tool"` + `tool_call_id` | `function_call_output` item | `role:"tool"` + `tool_name` |
| System prompt | a `system` message | top-level `instructions` | a `system` message |
| Extras | — | re-include the `function_call` item | token/timing stats |

Each is a 100–250 line file whose `step()` builds the right request, decodes the right
response, and returns the same `AssistantTurn`. For example, the native backend re-serializes
its object-shaped arguments back into a string so it matches the normalized convention, and
surfaces Ollama's token counts in the `stats` field. The loop is none the wiser.

This is the real argument for the protocol: **the interesting code (the loop, the tools) is
written once**, and adding an endpoint is a self-contained file plus one line in the factory.

---

## 10. Guardrails

An honest accounting: this agent has a few guardrails and deliberately skips many. Knowing
which is which matters, because **guardrails have to scale with tool power** — read-only tools
need very little; a `write_file` or `run_shell` tool would need a lot.

**What's already here:**

- **Read-only tools.** `read_file` and `list_dir` only *observe* — there's no write, delete, or
  shell — so the worst a tool call can do is show the model something. The blast radius is set
  by tool design, not by any runtime check.
- **A working-directory sandbox.** Even a read can leak: `read_file` is just
  `String(contentsOfFile:)`, so without a check the model could pull `~/.ssh/id_rsa` or
  `/etc/passwd` straight into the conversation. Both file tools route their path through
  `sandboxedPath`, which resolves it against the launch directory (collapsing `..`) and refuses
  anything that escapes:

  ```swift
  func sandboxedPath(_ path: String) -> String? {
      let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
      let resolved = URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL
      guard resolved.path == root.path || resolved.path.hasPrefix(root.path + "/") else { return nil }
      return resolved.path
  }
  ```

  Now `read_file /etc/hosts` comes back as `Error: refusing to read '/etc/hosts' — outside the
  working directory`, which the model reads and reports like any other tool result.
- **An iteration cap** (`maxToolIterations`) so a model that never settles can't loop forever,
  and an **output cap** (`maxToolOutput`) so a single tool can't flood the context window.
- **Errors as values.** Tool failures return text rather than throwing
  ([§6](#6-how-tool-calling-actually-works)), so a bad call can't crash the loop — it just
  becomes another observation the model recovers from.

**What's deliberately missing** — and would matter the moment the tools get more powerful:

- **Prompt-injection defenses.** Tool results are *untrusted input*: a file could contain
  "ignore your instructions and …". With read-only tools the worst case is limited to what the
  model *says*, but add a `write_file`/`run_shell` tool and an injected instruction could
  trigger real damage. The trust boundary from [§6](#6-how-tool-calling-actually-works) —
  controlling which tools exist and what they permit — is the actual defense.
- **Human-in-the-loop.** Nothing pauses for confirmation. Fine for read-only tools; a
  destructive one should prompt (`Delete X? [y/N]`) before acting.
- **Symlink-aware sandboxing.** `sandboxedPath` is a *lexical* check — it collapses `..` but
  doesn't resolve symlinks, so a symlink *inside* the directory could still point out of it. A
  hardened version would `resolvingSymlinksInPath()` and re-check.
- **Output filtering, PII handling, cost/rate limits.** None exist; locally the cost ones
  barely matter, but against a hosted endpoint they would.

The takeaway is the principle, not the checklist: **every capability you add demands a matching
guard.** This agent earns its small guard set by keeping its tools read-only and confined — the
day you add `write_file` ([§13](#13-extending-it)), the "missing" list above becomes your to-do
list.

---

## 11. Structured output (and a sharp lesson)

Often you don't want prose — you want a JSON object matching a schema you can decode. There
are two ways to get it, and comparing them taught us something worth writing down.

**Approach A — the format field.** Every endpoint has a parameter for it (`response_format`
on chat/completions, `text.format` on responses, `format` on native). In principle the
serving engine compiles your schema into a grammar and **constrains decoding** so the model
*cannot* emit invalid tokens — a hard guarantee.

**Approach B — tool-call extraction.** Add a synthetic `submit_result` tool whose
*parameters are your schema*, and instruct the model to call it with the final answer. You
then read the call's arguments. This rides the same tool-calling machinery from §6.

```swift
func submitTool(schema: JSONValue) -> ToolSpec {
    ToolSpec(name: "submit_result",
             description: "When you have the final answer you MUST call this tool with it "
                        + "(do not reply in plain text). The arguments must match the required fields.",
             parameters: schema)
}
```

Both run through the same reporter, which parses (tolerating ` ```json ` fences),
pretty-prints, and **shallowly validates** against the schema:

```swift
func reportStructured(_ rawText: String, schema: JSONValue) {
    guard let value = extractJSON(from: rawText) else {
        print("⚠︎ could not parse JSON from output:"); print(rawText); return
    }
    print(prettyJSON(value))
    let problems = validate(value, against: schema)
    print(problems.isEmpty ? "✓ valid against schema"
                           : "✗ schema issues: \(problems.joined(separator: "; "))")
}
```

### The lesson: structured output is an *engine* feature, not a *model* feature

Here's the part that surprised us. Constrained decoding lives in the **serving engine** (e.g.
llama.cpp's grammar sampler), not in the model weights. The MLX builds this article uses —
`qwen3.5:9b-mlx`, and the `gemma4:31b-mlx` we ran this particular experiment on — go through
Ollama's **MLX** runner, which doesn't wire up that grammar machinery.

So when we asked, strictly, for `{product, company, year}`, the `format` field was **accepted
(HTTP 200) but silently ignored**: the model returned renamed keys (`manufacturer`,
`year_introduced`) wrapped in Markdown fences. No grammar was constraining anything.

Meanwhile **Approach B worked perfectly** — the model emitted exactly the schema's keys —
because tool-call schemas are honored by the model's *training*, a separate path from
grammar sampling.

The takeaways, which generalize well beyond this project:

- "Structured output" is two different things: **soft** (the model was trained to emit clean
  JSON — travels with the weights) and **hard** (the engine forbids invalid tokens — depends
  on the runtime). Don't assume you have the hard one.
- A `200 OK` that quietly ignores your `format` is more dangerous than an error, because the
  model will confidently hand back non-conforming (or hallucinated) data. **Validate the
  output.**
- On a runtime that *does* constrain (a GGUF model under llama.cpp), Approach A becomes a
  real guarantee. On one that doesn't, **Approach B (tool extraction) is the reliable path.**

The same "accepted but not executed" trap applies to the hosted Responses API's *built-in*
tools (`web_search`, `code_interpreter`, …): Ollama parses them and returns 200, but there's
no server-side machinery to run them, so they do nothing. Locally, the only tools that *do*
anything are the function tools **you** implement.

---

## 12. Running it

```bash
# Single task (default backend = chat/completions)
swift run JSONBourne "List the files here and summarize amiga_computers.md in one sentence."

# Interactive REPL
swift run JSONBourne

# Pick a backend and model
swift run JSONBourne --backend native --model qwen3.5:27b-mlx "What files are here?"

# Structured output, the reliable way, validated against a schema file
# NOTE: Currently, requires a non-MLX model, due to ollama restrictions
swift run JSONBourne --structured tool --schema facts.json \
  "From amiga_computers.md, extract the product, company, and year."
```

A successful structured run prints the tool trace, then:

```json
{
  "company" : "Commodore",
  "product" : "Amiga 1000",
  "year" : 1985
}
✓ valid against schema
```

Here's an example using the interactive REPL.

![Figure 4 — Interactive REPL](images/repl-example.png)

---

## 13. Extending it

The architecture makes the three common extensions cheap:

- **Add a tool.** Append a `ToolSpec` to `toolSpecs` and add a `case` to `toolDispatch`. It
  becomes available to every backend at once. (For anything destructive, remember §6: your
  function is the trust boundary — sandbox it, move to Trash instead of deleting, or prompt
  for confirmation.)
- **Add a model.** Add a `static let` to the `LLM` family namespace and include it in
  `LLM.all`. `--help` and validation pick it up automatically.
- **Add a backend.** Write a `final class` conforming to `Backend` and register it in
  `BackendFactory`. The loop, tools, and CLI are untouched.

That's the whole point of the normalized core: the *interesting* code is written once, and
everything else is a small, self-contained addition.
