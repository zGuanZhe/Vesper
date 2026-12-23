import Foundation

/// `AIProviderProtocol` implementation backed by the local Antigravity CLI (`/opt/homebrew/bin/agy`).
/// Streams NDJSON turn events and propagates `conversation_id` via `.externalSessionID` so Vesper
/// sessions natively resume across turns and restarts using `--resume`.
public struct AntigravityProvider: AIProviderProtocol, Sendable {
    public let id = "antigravity"
    public let displayName = "Antigravity"

    public let binaryPath: String
    public let mode: String
    public let workingDirectory: String

    public static let curatedModels: [ModelDescriptor] = [
        ModelDescriptor(id: "Gemini Neon (Medium)"),
        ModelDescriptor(id: "Gemini Neon (High)"),
        ModelDescriptor(id: "Gemini Carbon (Low)"),
        ModelDescriptor(id: "Gemini Carbon (Medium)"),
        ModelDescriptor(id: "Gemini Helium (High)"),
        ModelDescriptor(id: "Claude Sonnet 5.5 (Medium)"),
        ModelDescriptor(id: "Claude Opus 5.5 (Medium)")
    ]

    public init(
        binaryPath: String = AppSettings.defaultAntigravityBinary,
        mode: String = "auto",
        workingDirectory: String = ""
    ) {
        self.binaryPath = binaryPath
        self.mode = mode
        self.workingDirectory = workingDirectory
    }

    public func listModels() async throws -> [ModelDescriptor] {
        Self.curatedModels
    }

    public func stream(request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        let binaryPath = self.binaryPath
        let mode = self.mode
        let workingDirectory = self.workingDirectory

        return AsyncThrowingStream { continuation in
            let runner = Task.detached(priority: .userInitiated) {
                guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
                    continuation.finish(throwing: AIError.cliUnavailable(binaryPath))
                    return
                }

                let prompt = Self.buildOutgoingPrompt(for: request)
                let args = AntigravityStreamParser.buildCLIArguments(
                    prompt: prompt,
                    model: request.model,
                    mode: mode,
                    resumeConversationID: request.externalSessionID
                )

                let process = Process()
                process.executableURL = URL(fileURLWithPath: binaryPath)
                process.arguments = args

                let cwd = Self.resolvedWorkingDirectory(workingDirectory)
                if FileManager.default.fileExists(atPath: cwd.path) {
                    process.currentDirectoryURL = cwd
                }

                // Ensure Homebrew & user tool bins are on PATH when launched from GUI .app.
                var env = ProcessInfo.processInfo.environment
                let extraPath = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin"
                env["PATH"] = extraPath + ":" + (env["PATH"] ?? "/usr/bin:/bin")
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                process.standardInput = FileHandle.nullDevice

                do {
                    try process.run()
                } catch {
                    continuation.finish(throwing: AIError.providerMessage("启动 Antigravity 失败：\(error.localizedDescription)"))
                    return
                }

                var emittedContent = false
                var reportedError: String?

                do {
                    try await withTaskCancellationHandler {
                        for try await line in stdoutPipe.fileHandleForReading.bytes.lines {
                            if Task.isCancelled {
                                if process.isRunning { process.terminate() }
                                throw AIError.cancelled
                            }
                            let parsed = AntigravityStreamParser.parseNDJSONLine(line, alreadyEmittedText: emittedContent)
                            if let err = parsed.errorMessage {
                                reportedError = err
                            }
                            for event in parsed.events {
                                if case .contentDelta(let d) = event, !d.isEmpty {
                                    emittedContent = true
                                }
                                continuation.yield(event)
                            }
                        }
                    } onCancel: {
                        if process.isRunning {
                            process.terminate()
                        }
                    }
                } catch let aiError as AIError where aiError == .cancelled {
                    continuation.finish(throwing: AIError.cancelled)
                    return
                } catch {
                    if Task.isCancelled {
                        if process.isRunning { process.terminate() }
                        continuation.finish(throwing: AIError.cancelled)
                        return
                    }
                }

                process.waitUntilExit()

                if let reportedError {
                    continuation.finish(throwing: AIError.providerMessage(reportedError))
                    return
                }

                if process.terminationStatus != 0 && !emittedContent {
                    let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    let stderrText = String(data: stderrData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let msg = stderrText.isEmpty
                        ? "Antigravity CLI 退出异常（exit \(process.terminationStatus)）。"
                        : String(stderrText.prefix(240))
                    continuation.finish(throwing: AIError.providerMessage(msg))
                    return
                }

                if !emittedContent {
                    continuation.finish(throwing: AIError.emptyResponse)
                    return
                }

                continuation.yield(.finished)
                continuation.finish()
            }

            continuation.onTermination = { _ in
                runner.cancel()
            }
        }
    }

    // MARK: - Helpers

    private static func resolvedWorkingDirectory(_ configured: String) -> URL {
        let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath, isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    private static func buildOutgoingPrompt(for request: ChatRequest) -> String {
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
