import Foundation

/// Lists the entries of a directory, one per line, with directories suffixed by `/`.
///
/// - Parameter path: The directory to list. Resolved against, and confined to, the current
///   working directory by ``sandboxedPath(_:)``; paths that escape it are refused.
/// - Returns: A newline-joined listing, `"(empty directory)"`, or an `"Error …"`
///   string. Like ``readFile(_:)``, it never throws — errors come back as text.
func listDir(_ path: String) -> String {
    guard let safePath = sandboxedPath(path) else {
        return "Error: refusing to list '\(path)' — outside the working directory"
    }
    let fm = FileManager.default
    do {
        let entries = try fm.contentsOfDirectory(atPath: safePath).sorted()
        if entries.isEmpty { return "(empty directory)" }
        return entries.map { name in
            var isDir: ObjCBool = false
            let full = (safePath as NSString).appendingPathComponent(name)
            fm.fileExists(atPath: full, isDirectory: &isDir)
            return isDir.boolValue ? "\(name)/" : name
        }.joined(separator: "\n")
    } catch {
        return "Error listing \(path): \(error.localizedDescription)"
    }
}
