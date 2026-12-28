import Foundation

public struct AntigravityProvider: AIProviderProtocol, Sendable {
    public let id = "antigravity"
    public let displayName = "Antigravity"

    public let binaryPath: String
    public let mode: String
    public let workingDirectory: String
    public let useLeanCUAgent: Bool
    public let autoApproveCU: Bool
    public let sessionKey: UUID?

    public static let curatedModels: [ModelDescriptor] = [
        ModelDescriptor(id: "Gemini Helium (Low)"),
        ModelDescriptor(id: "Gemini Helium (Medium)"),
        ModelDescriptor(id: "Gemini Helium (High)"),
        ModelDescriptor(id: "Claude Sonnet 5.5 (Low)"),
        ModelDescriptor(id: "Claude Sonnet 5.5 (Medium)"),
        ModelDescriptor(id: "Gemini Neon (Low)"),
        ModelDescriptor(id: "Gemini Neon (Medium)"),
        ModelDescriptor(id: "Gemini Neon (High)"),
        ModelDescriptor(id: "Gemini Carbon (Low)"),
        ModelDescriptor(id: "Gemini Carbon (Medium)"),
        ModelDescriptor(id: "Gemini Hydrogen (Low)"),
        ModelDescriptor(id: "Claude Opus 5.5 (Medium)")
    ]

    public init(
        binaryPath: String = AppSettings.defaultAntigravityBinary,
        mode: String = "auto",
        workingDirectory: String = "",
        useLeanCUAgent: Bool = true,
        autoApproveCU: Bool = true,
        sessionKey: UUID? = nil
    ) {
        self.binaryPath = binaryPath
        self.mode = mode
        self.workingDirectory = workingDirectory
        self.useLeanCUAgent = useLeanCUAgent
        self.autoApproveCU = autoApproveCU
        self.sessionKey = sessionKey
    }

    public func listModels() async throws -> [ModelDescriptor] {
        Self.curatedModels
    }

    public func makeWorkerConfig(model: String) -> AntigravityWorkerConfig {
        let agentName = useLeanCUAgent ? AntigravityComputerUseProfile.agentName : nil
        let settingsJSON = useLeanCUAgent
            ? AntigravityComputerUseProfile.sessionSettingsJSON(autoApprove: autoApproveCU)
            : nil
        return AntigravityWorkerConfig(
            binaryPath: binaryPath,
            model: model,
            mode: mode,
            workingDirectory: workingDirectory,
            agentName: agentName,
            disableSlashCommands: true,
            sessionSettingsJSON: settingsJSON
        )
    }

    public func stream(request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        let prompt = Self.buildOutgoingPrompt(for: request)
        let config = makeWorkerConfig(model: request.model)
        let key = sessionKey ?? UUID()
        return AntigravityWarmSessionPool.shared.streamTurn(
            sessionKey: key,
            config: config,
            prompt: prompt,
            resumeConversationID: request.externalSessionID
        )
    }

    // MARK: - Helpers

    public static func ensureEmptySoulDir() -> String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("Vesper/cu-empty-soul", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
    }

    public static func resolvedWorkingDirectory(_ configured: String) -> URL {
        let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath, isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    public static func buildOutgoingPrompt(for request: ChatRequest) -> String {
        guard let lastUser = request.messages.last(where: { $0.role == .user }) else {
            return ""
        }

        var textSegments: [String] = []
        var imagePaths: [String] = []

        for part in lastUser.parts {
            switch part {
            case .text(let t):
                let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { textSegments.append(trimmed) }
            case .quotedSnippet(let snippet, _):
                textSegments.append("「\(snippet)」")
            case .image(let data, let mime):
                if let saved = persistTempAttachment(data: data, mimeType: mime) {
                    imagePaths.append(saved)
                }
            }
        }

        var body = textSegments.isEmpty ? lastUser.displayText : textSegments.joined(separator: "\n\n")
        if !imagePaths.isEmpty {
            let pathsBlock = imagePaths.map { "- \($0)" }.joined(separator: "\n")
            body = "用户附带了当前屏幕截图，请先使用文件查看工具读取以下图片再回答：\n\(pathsBlock)\n\n\(body)"
        }

        if let frontmost = request.frontmostAppContext?.trimmingCharacters(in: .whitespacesAndNewlines),
           !frontmost.isEmpty,
           request.externalSessionID == nil {
            body = "[当前前台应用: \(frontmost)]\n\(body)"
        }

        // On a fresh Antigravity conversation (no resume ID), include compact prior history if branching from an existing Vesper chat.
        if request.externalSessionID == nil {
            let prior = request.messages.dropLast()
            if !prior.isEmpty {
                let summary = prior.suffix(6).map { msg -> String in
                    let who = msg.role == .user ? "用户" : "助手"
                    return "\(who)：\(msg.displayText.prefix(400))"
                }.joined(separator: "\n")
                body = "前情上下文：\n\(summary)\n\n当前问题：\n\(body)"
            }
        }

        return body
    }

    private static func persistTempAttachment(data: Data, mimeType: String) -> String? {
        let ext = mimeType.contains("png") ? "png" : "jpg"
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("Vesper/Attachments", isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        pruneOldAttachments(in: dir, maxFiles: 20, maxAge: 24 * 3600)
        let fileURL = dir.appendingPathComponent("screen-\(UUID().uuidString).\(ext)")
        do {
            try data.write(to: fileURL, options: Data.WritingOptions.atomic)
            return fileURL.path
        } catch {
            return nil
        }
    }

    private static func pruneOldAttachments(in dir: URL, maxFiles: Int, maxAge: TimeInterval) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let now = Date()
        var surviving: [(URL, Date)] = []
        for url in urls {
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if now.timeIntervalSince(mtime) > maxAge {
                try? fm.removeItem(at: url)
            } else {
                surviving.append((url, mtime))
            }
        }
        if surviving.count > maxFiles {
            surviving.sort { $0.1 > $1.1 }
            for (url, _) in surviving.dropFirst(maxFiles) {
                try? fm.removeItem(at: url)
            }
        }
    }
}
