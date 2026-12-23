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

    /// Exports a daily companion keepsake diary card combining today's affective snapshot and agy-soul memories.
    public static func archiveCompanionDiaryCard(
        characterName: String,
        userName: String,
        affect: AffectiveSnapshot,
        entries: [AgySoulBridge.JournalEntry],
        sharedFacts: String,
        coreImpressions: String,
        directoryPath: String,
        now: Date = Date()
    ) throws -> URL {
        let expanded = (directoryPath as NSString).expandingTildeInPath
        let dirURL = URL(fileURLWithPath: expanded, isDirectory: true)
            .appendingPathComponent("陪伴手账", isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let dayFmt = DateFormatter()
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        dayFmt.dateFormat = "yyyy-MM-dd"
        let dayStamp = dayFmt.string(from: now)
        let iso = ISO8601DateFormatter()

        let fileURL = dirURL.appendingPathComponent("\(dayStamp)_陪伴手账.md")
        let valencePct = Int(round(((affect.valence + 1.0) * 0.5) * 100))
        let energyPct = Int(round(affect.energy * 100))
        let warmthPct = Int(round(affect.warmth * 100))

        var lines: [String] = [
            "---",
            "title: \"\(dayStamp) · \(escapeYAML(characterName)) × \(escapeYAML(userName)) 陪伴手账\"",
            "type: vesper-companion-diary",
            "date: \(dayStamp)",
            "archived_at: \(iso.string(from: now))",
            "affect_valence: \(valencePct)",
            "affect_energy: \(energyPct)",
            "affect_warmth: \(warmthPct)",
            "tags:",
            "  - vesper",
            "  - companion-diary",
            "---",
            "",
            "# \(dayStamp) · 陪伴纪念卡",
            "",
            "> 心境记录：愉悦 \(valencePct)% · 活力 \(energyPct)% · 亲近 \(warmthPct)%",
            ""
        ]

        if !entries.isEmpty {
            lines.append("## 近期手账条目")
            for entry in entries.prefix(12) {
                let pinMark = entry.pinned ? "📌 " : ""
                let tagText = entry.tags.isEmpty ? "" : " `\(entry.tags.joined(separator: " · "))`"
                lines.append("- \(pinMark)**\(entry.date)**：\(entry.content)\(tagText)")
            }
            lines.append("")
        }

        let trimmedCore = coreImpressions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCore.isEmpty {
            lines.append("## 彼此印象与默契")
            lines.append(trimmedCore)
            lines.append("")
        }

        let trimmedShared = sharedFacts.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedShared.isEmpty {
            lines.append("## 共享事实")
            lines.append(trimmedShared)
            lines.append("")
        }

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
