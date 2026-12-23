import Foundation

/// Exports a `ConversationSession` as a clean Obsidian-compatible Markdown note with YAML frontmatter.
public enum ObsidianArchiver {
    public static func archive(
        session: ConversationSession,
        assistantName: String,
        directoryPath: String,
        now: Date = Date()
    ) throws -> URL {
        let expanded = (directoryPath as NSString).expandingTildeInPath
        let dirURL = URL(fileURLWithPath: expanded, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmm"
        let stamp = formatter.string(from: now)

        let iso = ISO8601DateFormatter()
        let titleSlug = sanitizeFilename(session.displayTitle)
        let filename = "\(stamp)_\(titleSlug).md"
        let fileURL = dirURL.appendingPathComponent(filename)

        var lines: [String] = [
            "---",
            "title: \"\(escapeYAML(session.displayTitle))\"",
            "type: vesper-archive",
            "backend: \(session.backend.rawValue)",
            "model: \"\(escapeYAML(session.modelID ?? ""))\"",
            "archived_at: \(iso.string(from: now))",
            "tags:",
            "  - vesper",
            "  - conversation",
            "---",
            ""
        ]
        lines.append(session.exportAsMarkdown(assistantName: assistantName))
        let markdown = lines.joined(separator: "\n")
        try Data(markdown.utf8).write(to: fileURL, options: .atomic)
        return fileURL
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = raw
            .components(separatedBy: forbidden)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "_")
        let prefix = String(cleaned.prefix(36))
        return prefix.isEmpty ? "Vesper对话" : prefix
    }

    private static func escapeYAML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
