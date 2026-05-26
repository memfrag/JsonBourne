import Foundation

/// Reads a UTF-8 text file and returns its contents (or a human-readable error).
///
/// The result is capped at ``maxToolOutput`` characters; anything longer is truncated
/// with a `…[truncated]` marker.
///
/// - Parameter path: The file path to read. Resolved against, and confined to, the current
///   working directory by ``sandboxedPath(_:)``; paths that escape it are refused.
/// - Returns: The file contents, `"(file is empty)"`, or an `"Error …"` string. This
///   function never throws: failures are returned as text so the model can read the
///   error like any other tool result and recover.
func readFile(_ path: String) -> String {
    guard let safePath = sandboxedPath(path) else {
        return "Error: refusing to read '\(path)' — outside the working directory"
    }
    do {
        let contents = try String(contentsOfFile: safePath, encoding: .utf8)
        if contents.isEmpty { return "(file is empty)" }
        if contents.count > AgentConfig.maxToolOutput {
            return String(contents.prefix(AgentConfig.maxToolOutput)) + "\n…[truncated]"
        }
        return contents
    } catch {
        return "Error reading \(path): \(error.localizedDescription)"
    }
}
