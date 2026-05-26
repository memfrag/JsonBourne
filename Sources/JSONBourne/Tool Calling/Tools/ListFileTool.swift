import Foundation

/// Lists the entries of a directory, one per line, with directories suffixed by `/`.
///
/// - Parameter path: The directory to list, resolved relative to the current working
///   directory.
/// - Returns: A newline-joined listing, `"(empty directory)"`, or an `"Error …"`
///   string. Like ``readFile(_:)``, it never throws — errors come back as text.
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
