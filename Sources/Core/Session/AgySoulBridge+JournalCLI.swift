import Foundation

extension AgySoulBridge {
    // MARK: - Transparent Memory & Journal Management (via official agy-soul CLI)

    public struct JournalEntry: Sendable, Identifiable, Equatable {
        public let id: String
        public let date: String
        public let content: String
        public let tags: [String]
        public let pinned: Bool

        public init(id: String, date: String, content: String, tags: [String] = [], pinned: Bool = false) {
            self.id = id
            self.date = date
            self.content = content
            self.tags = tags
            self.pinned = pinned
        }
    }

    public struct MemoryBundle: Sendable, Equatable {
        public let characterID: String
        public let userID: String
        public let sharedFacts: String
        public let coreImpressions: String
        public let entries: [JournalEntry]
        public let journalFilePath: String?

        public init(
            characterID: String,
            userID: String,
            sharedFacts: String,
            coreImpressions: String,
            entries: [JournalEntry],
            journalFilePath: String?
        ) {
            self.characterID = characterID
            self.userID = userID
            self.sharedFacts = sharedFacts
            self.coreImpressions = coreImpressions
            self.entries = entries
            self.journalFilePath = journalFilePath
        }
    }

    /// Reads the structured memory & journal bundle directly through `agy-soul`'s `memory-cli.mjs list --json`.
    public static func loadMemoryBundle(
        dataDirectory: URL = defaultDataDirectory,
        nodePath: String = defaultNodePath,
        cliPath: String = defaultMemoryCLIPath
    ) -> MemoryBundle? {
        guard let snap = loadSnapshot(from: dataDirectory),
              isMemoryCLIAvailable(nodePath: nodePath, cliPath: cliPath) else { return nil }

        let args = ["list", "--char", snap.characterID, "--user", snap.userID, "--data-dir", dataDirectory.path, "--json"]
        guard let stdout = runCLICapturingOutput(nodePath: nodePath, cliPath: cliPath, args: args),
              let data = stdout.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let shared = (root["shared"] as? [String: Any])?["content"] as? String ?? ""
        let core = (root["core"] as? [String: Any])?["content"] as? String ?? ""
        let filePath = root["filePath"] as? String
        let rawEntries = root["journal"] as? [[String: Any]] ?? []
        let entries: [JournalEntry] = rawEntries.compactMap { item in
            guard let id = item["id"] as? String,
                  let content = item["content"] as? String else { return nil }
            let date = item["date"] as? String ?? ""
            let tags = item["tags"] as? [String] ?? []
            let pinned = item["pinned"] as? Bool ?? false
            return JournalEntry(id: id, date: date, content: content, tags: tags, pinned: pinned)
        }
        return MemoryBundle(
            characterID: snap.characterID,
            userID: snap.userID,
            sharedFacts: shared,
            coreImpressions: core,
            entries: entries,
            journalFilePath: filePath
        )
    }

    @discardableResult
    public static func addJournalEntry(
        content: String,
        tags: [String] = ["vesper"],
        pinned: Bool = false,
        dataDirectory: URL = defaultDataDirectory,
        nodePath: String = defaultNodePath,
        cliPath: String = defaultMemoryCLIPath
    ) -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let snap = loadSnapshot(from: dataDirectory),
              isMemoryCLIAvailable(nodePath: nodePath, cliPath: cliPath) else { return false }

        var args = ["add-journal", "--char", snap.characterID, "--user", snap.userID, "--content", trimmed, "--data-dir", dataDirectory.path, "--force"]
        if !tags.isEmpty {
            args += ["--tags", tags.joined(separator: ",")]
        }
        if pinned {
            args.append("--pinned")
        }
        return runCLI(nodePath: nodePath, cliPath: cliPath, args: args)
    }

    @discardableResult
    public static func togglePinJournalEntry(
        id: String,
        unpin: Bool,
        dataDirectory: URL = defaultDataDirectory,
        nodePath: String = defaultNodePath,
        cliPath: String = defaultMemoryCLIPath
    ) -> Bool {
        guard !id.isEmpty,
              let snap = loadSnapshot(from: dataDirectory),
              isMemoryCLIAvailable(nodePath: nodePath, cliPath: cliPath) else { return false }

        var args = ["pin", "--char", snap.characterID, "--user", snap.userID, "--id", id, "--data-dir", dataDirectory.path, "--force"]
        if unpin { args.append("--unpin") }
        return runCLI(nodePath: nodePath, cliPath: cliPath, args: args)
    }

    @discardableResult
    public static func deleteJournalEntry(
        id: String,
        dataDirectory: URL = defaultDataDirectory,
        nodePath: String = defaultNodePath,
        cliPath: String = defaultMemoryCLIPath
    ) -> Bool {
        guard !id.isEmpty,
              let snap = loadSnapshot(from: dataDirectory),
              isMemoryCLIAvailable(nodePath: nodePath, cliPath: cliPath) else { return false }

        let args = ["delete-journal", "--char", snap.characterID, "--user", snap.userID, "--id", id, "--data-dir", dataDirectory.path, "--force"]
        return runCLI(nodePath: nodePath, cliPath: cliPath, args: args)
    }

    @discardableResult
    public static func saveSharedFacts(
        _ content: String,
        dataDirectory: URL = defaultDataDirectory,
        nodePath: String = defaultNodePath,
        cliPath: String = defaultMemoryCLIPath
    ) -> Bool {
        guard let snap = loadSnapshot(from: dataDirectory),
              isMemoryCLIAvailable(nodePath: nodePath, cliPath: cliPath) else { return false }

        let args = ["set-shared", "--user", snap.userID, "--content", content, "--data-dir", dataDirectory.path, "--force"]
        return runCLI(nodePath: nodePath, cliPath: cliPath, args: args)
    }

    @discardableResult
    public static func saveCoreImpressions(
        _ content: String,
        dataDirectory: URL = defaultDataDirectory,
        nodePath: String = defaultNodePath,
        cliPath: String = defaultMemoryCLIPath
    ) -> Bool {
        guard let snap = loadSnapshot(from: dataDirectory),
              isMemoryCLIAvailable(nodePath: nodePath, cliPath: cliPath) else { return false }

        let args = ["set-core", "--char", snap.characterID, "--user", snap.userID, "--content", content, "--data-dir", dataDirectory.path, "--force"]
        return runCLI(nodePath: nodePath, cliPath: cliPath, args: args)
    }

    // MARK: - Internal Parsers & CLI Runner

    static func runCLI(nodePath: String, cliPath: String, args: [String]) -> Bool {
        runCLICapturingOutput(nodePath: nodePath, cliPath: cliPath, args: args) != nil
    }

    static func runCLICapturingOutput(nodePath: String, cliPath: String, args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: nodePath)
        proc.arguments = [cliPath] + args
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        proc.standardInput = FileHandle.nullDevice
        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    /// Parses `agy-soul`'s `journal.md` (`<!-- soul-entry ... -->` blocks), returning the latest compact entries.
    static func parseRecentJournalEntries(_ raw: String, limit: Int = 5) -> [String] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var entries: [String] = []
        var current: [String] = []
        var inEntry = false

        func flush() {
            let joined = current.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                entries.append(String(joined.prefix(180)))
            }
            current.removeAll(keepingCapacity: true)
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("<!--") && trimmed.contains("soul-entry") {
                if inEntry { flush() }
                inEntry = true
                continue
            }
            if inEntry {
                if trimmed == "---" { continue }
                if !trimmed.isEmpty { current.append(trimmed) }
            }
        }
        if inEntry { flush() }
        return Array(entries.suffix(limit).reversed())
    }

    static func parseFrontmatterMarkdown(_ raw: String) -> (meta: [String: String], body: String) {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n") else {
            return ([:], normalized.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let afterOpen = normalized.index(normalized.startIndex, offsetBy: 4)
        guard let closeRange = normalized.range(of: "\n---\n", range: afterOpen..<normalized.endIndex) else {
            return ([:], normalized.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let header = String(normalized[afterOpen..<closeRange.lowerBound])
        let body = String(normalized[closeRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)

        var meta: [String: String] = [:]
        for line in header.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty && !value.isEmpty {
                meta[key] = value
            }
        }
        return (meta, body)
    }
}
