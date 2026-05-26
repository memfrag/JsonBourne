import Foundation

/// Confines a tool's file path to the working directory.
///
/// `read_file` and `list_dir` are the agent's only window onto the filesystem, and the model
/// can ask for *any* path it likes — including `/etc/passwd` or `~/.ssh/id_rsa`. This helper
/// resolves the requested path against the current working directory (collapsing `..`) and
/// rejects anything that escapes it, so a tool call can only ever touch files under the
/// directory the agent was launched from.
///
/// - Parameter path: The path the model asked for (relative or absolute).
/// - Returns: The validated absolute path, or `nil` if it resolves outside the working
///   directory.
///
/// - Note: This is a *lexical* check — it collapses `..` but does not resolve symlinks. A
///   hardened version would also call `resolvingSymlinksInPath()` and re-check, so a symlink
///   inside the directory couldn't point out of it.
func sandboxedPath(_ path: String) -> String? {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
    let resolved = URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL
    guard resolved.path == root.path || resolved.path.hasPrefix(root.path + "/") else {
        return nil
    }
    return resolved.path
}
