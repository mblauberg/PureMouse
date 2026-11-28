import Foundation

/// The person's Shortcuts by name, from `/usr/bin/shortcuts list`, for the Run Shortcut editor.
/// Read on demand when that editor opens; never cached or watched.
public enum ShortcutsLibrary {
    static let tool = URL(fileURLWithPath: "/usr/bin/shortcuts")

    /// The names in Finder's order; empty when the tool is missing or fails.
    public static func names() async -> [String] {
        await Task.detached(priority: .userInitiated) { list() }.value
    }

    private static func list() -> [String] {
        let process = Process()
        process.executableURL = tool
        process.arguments = ["list"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        // Read to the end before waiting, so a long list cannot fill the pipe and stall the tool.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return [] }
        return parse(String(decoding: data, as: UTF8.self))
    }

    /// One name per line, as `shortcuts list` prints them: blank lines dropped, each name once, in
    /// Finder's order.
    public static func parse(_ output: String) -> [String] {
        var seen = Set<String>()
        return output.split(whereSeparator: { $0.isNewline }).map { String($0) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert($0).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
