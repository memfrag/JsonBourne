import Foundation

// MARK: - Config

let endpoint = URL(string: "http://localhost:11434/v1/chat/completions")!
let model = "gemma4:31b-mlx"
let maxToolIterations = 12     // stop a runaway tool loop
let maxToolOutput = 20_000     // cap bytes fed back to the model per tool call

// MARK: - JSON value (for dynamic tool-parameter schemas)

/// A minimal recursive JSON type so we can express arbitrary JSON Schema for tool
/// parameters without a concrete struct per tool.
indirect enum JSONValue: Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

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

// MARK: - OpenAI-compatible wire models

/// One message serves every role (system / user / assistant / tool).
/// Optionals are omitted on encode, so each role sends only the fields it needs.
struct Message: Codable {
    var role: String
    var content: String?
    var reasoning: String?          // gemma returns its chain-of-thought here
    var tool_calls: [ToolCall]?
    var tool_call_id: String?

    init(role: String, content: String? = nil, reasoning: String? = nil,
         tool_calls: [ToolCall]? = nil, tool_call_id: String? = nil) {
        self.role = role
        self.content = content
        self.reasoning = reasoning
        self.tool_calls = tool_calls
        self.tool_call_id = tool_call_id
    }
}

struct ToolCall: Codable {
    let id: String
    let type: String
    let function: FunctionCall
}

struct FunctionCall: Codable {
    let name: String
    let arguments: String           // JSON encoded as a *string* — parse it again
}

struct Tool: Codable {
    let type: String
    let function: FunctionSpec
}

struct FunctionSpec: Codable {
    let name: String
    let description: String
    let parameters: JSONValue
}

struct ChatRequest: Codable {
    let model: String
    let messages: [Message]
    let tools: [Tool]
    let stream: Bool
}

struct ChatResponse: Codable {
    let choices: [Choice]
}

struct Choice: Codable {
    let message: Message
    let finish_reason: String?
}

enum AgentError: Error, CustomStringConvertible {
    case http(Int, String)
    case empty
    var description: String {
        switch self {
        case .http(let code, let body): return "HTTP \(code): \(body)"
        case .empty: return "Model returned no choices"
        }
    }
}

// MARK: - Tool definitions (read-only)

private func stringProperty(_ desc: String) -> JSONValue {
    .object(["type": .string("string"), "description": .string(desc)])
}

private func objectSchema(properties: [String: JSONValue], required: [String]) -> JSONValue {
    .object([
        "type": .string("object"),
        "properties": .object(properties),
        "required": .array(required.map { .string($0) }),
    ])
}

let toolSpecs: [Tool] = [
    Tool(type: "function", function: FunctionSpec(
        name: "read_file",
        description: "Read the UTF-8 text contents of a file at the given path.",
        parameters: objectSchema(
            properties: ["path": stringProperty("Path to the file to read")],
            required: ["path"]))),
    Tool(type: "function", function: FunctionSpec(
        name: "list_dir",
        description: "List the files and subdirectories at a path. Defaults to the current directory.",
        parameters: objectSchema(
            properties: ["path": stringProperty("Directory path to list. Defaults to '.'")],
            required: []))),
]

// MARK: - Tool implementations

func readFile(_ path: String) -> String {
    do {
        let contents = try String(contentsOfFile: path, encoding: .utf8)
        if contents.isEmpty { return "(file is empty)" }
        if contents.count > maxToolOutput {
            return String(contents.prefix(maxToolOutput)) + "\n…[truncated]"
        }
        return contents
    } catch {
        return "Error reading \(path): \(error.localizedDescription)"
    }
}

func listDir(_ path: String) -> String {
    let fm = FileManager.default
    do {
        let entries = try fm.contentsOfDirectory(atPath: path).sorted()
        if entries.isEmpty { return "(empty directory)" }
        return entries.map { name in
            var isDir: ObjCBool = false
            let full = (path as NSString).appendingPathComponent(name)
            fm.fileExists(atPath: full, isDirectory: &isDir)
            return isDir.boolValue ? "\(name)/" : name
        }.joined(separator: "\n")
    } catch {
        return "Error listing \(path): \(error.localizedDescription)"
    }
}

/// Parse the tool-call arguments (a JSON string) and route to the right function.
/// Tools always return a String — errors travel back to the model so it can recover.
func dispatch(_ call: ToolCall) -> String {
    let argsData = Data(call.function.arguments.utf8)
    let parsed = (try? JSONSerialization.jsonObject(with: argsData)) as? [String: Any] ?? [:]
    switch call.function.name {
    case "read_file":
        guard let path = parsed["path"] as? String else { return "Error: missing 'path' argument" }
        return readFile(path)
    case "list_dir":
        return listDir((parsed["path"] as? String) ?? ".")
    default:
        return "Error: unknown tool '\(call.function.name)'"
    }
}

// MARK: - HTTP client

func chat(_ messages: [Message]) async throws -> Message {
    let body = ChatRequest(model: model, messages: messages, tools: toolSpecs, stream: false)
    var req = URLRequest(url: endpoint)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONEncoder().encode(body)

    let (data, response) = try await URLSession.shared.data(for: req)
    guard let http = response as? HTTPURLResponse else { throw AgentError.empty }
    guard (200..<300).contains(http.statusCode) else {
        throw AgentError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "<no body>")
    }
    guard let first = try JSONDecoder().decode(ChatResponse.self, from: data).choices.first else {
        throw AgentError.empty
    }
    return first.message
}

// MARK: - The agentic loop

let dim = "\u{001B}[2m", cyan = "\u{001B}[36m", reset = "\u{001B}[0m"

func runLoop(_ messages: inout [Message]) async throws {
    for _ in 0..<maxToolIterations {
        var reply = try await chat(messages)

        if let reasoning = reply.reasoning, !reasoning.isEmpty {
            print("\(dim)[thinking] \(reasoning)\(reset)")
        }
        reply.reasoning = nil               // keep history clean; don't resend the CoT
        messages.append(reply)              // preserve the assistant turn (may carry tool_calls)

        guard let calls = reply.tool_calls, !calls.isEmpty else {
            if let text = reply.content, !text.isEmpty { print(text) }
            return                          // no tools requested → this was the final answer
        }

        for call in calls {                 // run every requested tool, feed each result back
            let result = dispatch(call)
            let preview = result.replacingOccurrences(of: "\n", with: " ").prefix(80)
            print("\(cyan)  ↳ \(call.function.name)(\(call.function.arguments)) → \(preview)\(reset)")
            messages.append(Message(role: "tool", content: result, tool_call_id: call.id))
        }
    }
    print("Hit max tool iterations (\(maxToolIterations)).")
}

// MARK: - Entry point (single-task if given args, otherwise REPL)

let systemPrompt = """
You are a helpful assistant with two read-only filesystem tools:
- read_file(path): read a UTF-8 text file.
- list_dir(path): list a directory (defaults to the current directory).
Call the tools when you need to inspect the filesystem. Once you have what you \
need, answer the user directly and concisely.
"""

func runAgent() async throws {
    var messages: [Message] = [Message(role: "system", content: systemPrompt)]
    let args = Array(CommandLine.arguments.dropFirst())

    if !args.isEmpty {
        messages.append(Message(role: "user", content: args.joined(separator: " ")))
        try await runLoop(&messages)
    } else {
        print("Agent REPL — \(model). Empty line or /exit to quit.")
        while true {
            print("\n> ", terminator: "")
            guard let line = readLine(), line != "/exit", !line.isEmpty else { break }
            messages.append(Message(role: "user", content: line))
            do { try await runLoop(&messages) }
            catch { print("Error: \(error)") }
        }
        print("Bye.")
    }
}

try await runAgent()
