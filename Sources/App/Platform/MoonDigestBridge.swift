import AppKit
import Foundation
import OSLog
import UniformTypeIdentifiers
import VesperCore

struct MoonDigestVideoPayload: Sendable {
    let title: String?
    let author: String?
    let url: String?
    let transcriptText: String
    let sourceLabel: String
}

enum MoonDigestBridgeError: LocalizedError, Sendable {
    case noVideoFound
    case hubUnavailable(detectedURL: String?)
    case extensionNotConnected(detectedURL: String?)
    case remoteError(String)

    var errorDescription: String? {
        switch self {
        case .noVideoFound:
            return "未检测到视频或字幕：先在 MoonDigest 点「复制 Markdown」/「写入 Obsidian」，或打开 B站/YouTube 页再试。"
        case .hubUnavailable:
            return "未连上 MoonDigest 后台：可点插件「复制 Markdown」后重试，或确认本机 Node 与 MCP 开关已开。"
        case .extensionNotConnected:
            return "本地服务已就绪，请在 Chrome 的 MoonDigest「设置 → MCP」打开开关（约 1 分钟内连上），或先点「复制 Markdown」。"
        case .remoteError(let msg):
            return "读取视频失败：\(msg)"
        }
    }
}

/// Integrates Vesper cleanly with `PathGao/MoonDigest` through three zero-friction paths:
/// 1. Direct local WebSocket relay (`ws://127.0.0.1:47823/client`, same IPC protocol as `moondigest-mcp`)
/// 2. MoonDigest clipboard export ("复制 Markdown" / downloaded SRT/TXT subtitles)
/// 3. Recently exported Obsidian Markdown notes in `~/Obsidian/Note/MoonDigest` ("写入 Obsidian")
enum MoonDigestBridge {
    private static let logger = Logger(subsystem: "com.guan.Vesper", category: "moonDigest")
    private static let defaultHubURL = URL(string: "ws://127.0.0.1:47823/client")!

    private static var localHubScriptURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Vesper/Tools/moondigest-mcp/node_modules/moondigest-mcp/server.js")
    }

    private static let nodeSearchPaths = [
        "/opt/homebrew/bin/node",
        "/usr/local/bin/node",
        "/usr/bin/node"
    ]

    /// Proactively ensures the shared `moondigest-mcp --hub` daemon is listening on `127.0.0.1:47823`
    /// at app launch and holds a lightweight keepalive client so Chrome's MoonDigest extension stays warm.
    static func warmUpHubIfInstalled() {
        Task.detached(priority: .utility) {
            let ready = await ensureHubRunning()
            if ready {
                await MoonDigestHubKeepAlive.shared.connectIfNeeded()
            }
        }
    }

    private static func ensureHubRunning() async -> Bool {
        if await isHubReachable() {
            return true
        }
        let scriptURL = localHubScriptURL
        guard FileManager.default.fileExists(atPath: scriptURL.path),
              let nodePath = nodeSearchPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return false
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: nodePath)
        proc.arguments = [scriptURL.path, "--hub"]
        proc.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            logger.info("Spawned shared moondigest-mcp --hub (pid=\(proc.processIdentifier))")
        } catch {
            logger.error("Failed to spawn moondigest-mcp --hub: \(error.localizedDescription, privacy: .public)")
            return false
        }

        // Wait briefly for the hub WebSocket server to bind 127.0.0.1:47823.
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(120))
            if await isHubReachable() {
                return true
            }
        }
        return false
    }

    private static func isHubReachable() async -> Bool {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.2
        config.timeoutIntervalForResource = 1.5
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let task = session.webSocketTask(with: defaultHubURL)
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }

        do {
            let hello: [String: Any] = ["type": "hello", "build": ["version": "0.2.0", "mtime": 0]]
            try await sendJSON(hello, on: task)
            let reply = try await receiveJSON(on: task, timeoutSeconds: 1.2)
            return (reply["type"] as? String) == "welcome"
        } catch {
            return false
        }
    }

    /// Resolves video transcript context using the fastest available source:
    /// explicit URL (if given) -> clipboard MoonDigest Markdown/subtitles -> Chrome active video via WS -> latest MoonDigest Obsidian note.
    static func resolveVideoForSummary(
        explicitURL: String?,
        moonDigestObsidianDir: String
    ) async throws -> MoonDigestVideoPayload {
        // 1. Explicit URL provided by user (pasted or selected): query MoonDigest WS bridge directly.
        if let explicitURL, VideoDigestHelper.classifyVideoURL(explicitURL) != nil {
            do {
                return try await fetchVideoViaWebSocket(url: explicitURL)
            } catch let err as MoonDigestBridgeError {
                // Fall back to clipboard or recent Obsidian note if user copied/exported the video manually.
                if let clip = readClipboardTranscript() {
                    return clip
                }
                if let note = readLatestObsidianNote(in: moonDigestObsidianDir, maxAgeSeconds: 1800) {
                    return note
                }
                throw err
            }
        }

        // 2. Clipboard already holds MoonDigest Markdown or timestamped subtitles ("复制 Markdown").
        if let clip = readClipboardTranscript() {
            logger.info("Resolved video transcript from clipboard")
            return clip
        }

        // 3. Check Chrome's active tab for a Bilibili / YouTube video and query MoonDigest WS bridge.
        let chromeTab = await fetchChromeActiveVideoTab()
        let clipboardURL = readClipboardVideoURL()
        let candidateURL = chromeTab?.url ?? clipboardURL

        if let candidateURL {
            do {
                return try await fetchVideoViaWebSocket(url: candidateURL)
            } catch let err as MoonDigestBridgeError {
                // If MCP switch isn't on yet, seamlessly pick up a freshly exported Obsidian note from MoonDigest.
                if let note = readLatestObsidianNote(in: moonDigestObsidianDir, maxAgeSeconds: 1800) {
                    logger.info("Fell back to recent MoonDigest Obsidian note")
                    return note
                }
                throw err
            }
        }

        // 4. Recent Obsidian export in ~/Obsidian/Note/MoonDigest ("写入 Obsidian").
        if let note = readLatestObsidianNote(in: moonDigestObsidianDir, maxAgeSeconds: 3600) {
            logger.info("Resolved video transcript from Obsidian MoonDigest directory")
            return note
        }

        throw MoonDigestBridgeError.noVideoFound
    }

    /// Grabs a single JPEG video frame at `seconds` via MoonDigest's local WS bridge when connected.
    static func fetchFrameViaWebSocket(url: String, at seconds: Int, maxWidth: Int = 1280) async -> ImageAttachment? {
        let canonicalURL = VideoDigestHelper.classifyVideoURL(url)?.url ?? url
        do {
            let dataObj = try await sendHubRequest(
                method: "frame",
                params: [
                    "url": canonicalURL,
                    "at": max(0, seconds),
                    "maxWidth": maxWidth
                ],
                timeoutSeconds: 20
            )
            let b64: String?
            if let dataURL = dataObj["image"] as? String ?? dataObj["dataUrl"] as? String ?? dataObj["dataURL"] as? String,
               let comma = dataURL.firstIndex(of: ",") {
                b64 = String(dataURL[dataURL.index(after: comma)...])
            } else if let raw = dataObj["base64"] as? String ?? dataObj["jpeg"] as? String {
                b64 = raw
            } else {
                b64 = nil
            }
            guard let b64,
                  let imgData = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
                  let rep = NSBitmapImageRep(data: imgData) else {
                return nil
            }
            let actualSec = (dataObj["at"] as? Double).map { Int(round($0)) }
                ?? (dataObj["actualTime"] as? Double).map { Int(round($0)) }
                ?? seconds
            return ImageAttachment(
                data: imgData,
                mimeType: "image/jpeg",
                pixelWidth: rep.pixelsWide,
                pixelHeight: rep.pixelsHigh,
                label: "视频画面 \(VideoDigestHelper.formatClock(actualSec))"
            )
        } catch {
            logger.info("frame skipped/failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - Local Zero-MCP Sources

    static func readClipboardTranscript() -> MoonDigestVideoPayload? {
        guard let raw = NSPasteboard.general.string(forType: .string),
              let detected = VideoDigestHelper.detectMoonDigestTranscript(in: raw) else {
            return nil
        }
        return MoonDigestVideoPayload(
            title: detected.title,
            author: detected.author,
            url: detected.url,
            transcriptText: detected.body,
            sourceLabel: "剪贴板字幕"
        )
    }

    static func readClipboardVideoURL() -> String? {
        guard let raw = NSPasteboard.general.string(forType: .string) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 600 else { return nil }
        return VideoDigestHelper.extractVideoURL(from: trimmed)?.url
    }

    static func readLatestObsidianNote(in rawDirectoryPath: String, maxAgeSeconds: TimeInterval) -> MoonDigestVideoPayload? {
        let trimmedDir = rawDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDir.isEmpty else { return nil }
        let expanded = (trimmedDir as NSString).expandingTildeInPath
        let rootURL = URL(fileURLWithPath: expanded, isDirectory: true)
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return nil }

        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let now = Date()
        var newestURL: URL?
        var newestDate: Date = .distantPast

        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            guard ext == "md" || ext == "srt" || ext == "txt" else { continue }
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true,
                  let modDate = values.contentModificationDate else { continue }
            guard now.timeIntervalSince(modDate) <= maxAgeSeconds else { continue }
            if modDate > newestDate {
                newestDate = modDate
                newestURL = fileURL
            }
        }

        guard let newestURL,
              let content = try? String(contentsOf: newestURL, encoding: .utf8),
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let detected = VideoDigestHelper.detectMoonDigestTranscript(in: content)
        let fallbackTitle = newestURL.deletingPathExtension().lastPathComponent
        return MoonDigestVideoPayload(
            title: detected?.title ?? fallbackTitle,
            author: detected?.author,
            url: detected?.url ?? VideoDigestHelper.extractVideoURL(from: content)?.url,
            transcriptText: VideoDigestHelper.clipTranscript(detected?.body ?? content),
            sourceLabel: "Obsidian · MoonDigest"
        )
    }

    // MARK: - Chrome Active Tab Inspection (On-Demand Only)

    private static func fetchChromeActiveVideoTab() async -> (url: String, title: String)? {
        let isChromeRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.google.Chrome"
        }
        guard isChromeRunning else { return nil }

        return await Task.detached(priority: .userInitiated) {
            let script = """
            tell application "Google Chrome"
                if (count of windows) > 0 then
                    set t to active tab of front window
                    return (URL of t) & linefeed & (title of t)
                end if
            end tell
            return ""
            """
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            do {
                try proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else { return nil }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                guard let output = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                    !output.isEmpty else { return nil }
                let parts = output.components(separatedBy: .newlines)
                let url = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                guard let parsed = VideoDigestHelper.classifyVideoURL(url) else { return nil }
                return (url: parsed.url, title: title)
            } catch {
                return nil
            }
        }.value
    }

    // MARK: - Direct MoonDigest Local WebSocket Hub Protocol (ws://127.0.0.1:47823/client)

    private static func fetchVideoViaWebSocket(url: String) async throws -> MoonDigestVideoPayload {
        let canonicalURL = VideoDigestHelper.classifyVideoURL(url)?.url ?? url
        let dataObj: [String: Any]
        do {
            dataObj = try await sendHubRequest(
                method: "get",
                params: ["url": canonicalURL],
                timeoutSeconds: 35
            )
        } catch let err as MoonDigestBridgeError {
            switch err {
            case .hubUnavailable:
                throw MoonDigestBridgeError.hubUnavailable(detectedURL: canonicalURL)
            case .extensionNotConnected:
                throw MoonDigestBridgeError.extensionNotConnected(detectedURL: canonicalURL)
            default:
                throw err
            }
        }

        let title = dataObj["title"] as? String
        let author = dataObj["author"] as? String
        let finalURL = (dataObj["url"] as? String) ?? canonicalURL
        let formatted = formatMoonDigestVideoPayload(dataObj, fallbackURL: finalURL)
        return MoonDigestVideoPayload(
            title: title,
            author: author,
            url: finalURL,
            transcriptText: VideoDigestHelper.clipTranscript(formatted),
            sourceLabel: "MoonDigest 直连"
        )
    }

    private static func sendHubRequest(
        method: String,
        params: [String: Any],
        timeoutSeconds: Double
    ) async throws -> [String: Any] {
        _ = await ensureHubRunning()

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds + 5
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let task = session.webSocketTask(with: defaultHubURL)
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }

        // 1. Handshake with shared moondigest-mcp hub
        let helloPayload: [String: Any] = [
            "type": "hello",
            "build": ["version": "0.2.0", "mtime": 0]
        ]
        do {
            try await sendJSON(helloPayload, on: task)
            let welcome = try await receiveJSON(on: task, timeoutSeconds: 4.0)
            guard (welcome["type"] as? String) == "welcome" else {
                throw MoonDigestBridgeError.hubUnavailable(detectedURL: nil)
            }
        } catch let err as MoonDigestBridgeError {
            throw err
        } catch {
            throw MoonDigestBridgeError.hubUnavailable(detectedURL: nil)
        }

        // 2. Send RPC call
        let reqID = "vesper-\(UUID().uuidString.prefix(8))"
        let rpcPayload: [String: Any] = [
            "id": reqID,
            "method": method,
            "params": params
        ]
        try await sendJSON(rpcPayload, on: task)

        while true {
            let reply = try await receiveJSON(on: task, timeoutSeconds: timeoutSeconds)
            if (reply["type"] as? String) == "stopping" {
                throw MoonDigestBridgeError.hubUnavailable(detectedURL: nil)
            }
            guard (reply["id"] as? String) == reqID else { continue }
            if let ok = reply["ok"] as? Bool, ok, let data = reply["data"] as? [String: Any] {
                return data
            }
            let code = (reply["code"] as? String) ?? ""
            let msg = (reply["error"] as? String) ?? "未知错误"
            if code == "NOT_CONNECTED" {
                throw MoonDigestBridgeError.extensionNotConnected(detectedURL: nil)
            }
            throw MoonDigestBridgeError.remoteError(msg)
        }
    }

    private static func sendJSON(_ obj: [String: Any], on task: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: obj)
        guard let str = String(data: data, encoding: .utf8) else {
            throw MoonDigestBridgeError.remoteError("JSON 编码失败")
        }
        try await task.send(.string(str))
    }

    private static func receiveJSON(on task: URLSessionWebSocketTask, timeoutSeconds: Double) async throws -> [String: Any] {
        let rawData = try await receiveRawData(on: task, timeoutSeconds: timeoutSeconds)
        guard let dict = try JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            throw MoonDigestBridgeError.remoteError("返回数据格式异常")
        }
        return dict
    }

    private static func receiveRawData(on task: URLSessionWebSocketTask, timeoutSeconds: Double) async throws -> Data {
        try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                let message = try await task.receive()
                switch message {
                case .string(let s):
                    return Data(s.utf8)
                case .data(let d):
                    return d
                @unknown default:
                    throw MoonDigestBridgeError.remoteError("不支持的 WebSocket 消息")
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeoutSeconds))
                throw MoonDigestBridgeError.remoteError("等待 MoonDigest 响应超时")
            }
            guard let first = try await group.next() else {
                throw MoonDigestBridgeError.remoteError("未收到响应")
            }
            group.cancelAll()
            return first
        }
    }

    /// Formats the JSON returned by MoonDigest extension's `get_video` into compact readable text.
    private static func formatMoonDigestVideoPayload(_ d: [String: Any], fallbackURL: String) -> String {
        var lines: [String] = []
        func add(_ label: String, _ value: String?) {
            if let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                lines.append("\(label): \(v)")
            }
        }

        add("Title", d["title"] as? String)
        add("Author", d["author"] as? String)
        add("Date", d["uploadDate"] as? String)
        if let dur = d["duration"] as? Double, dur > 0 {
            add("Duration", VideoDigestHelper.formatClock(Int(dur)))
        } else if let dur = d["duration"] as? Int, dur > 0 {
            add("Duration", VideoDigestHelper.formatClock(dur))
        }
        add("URL", (d["url"] as? String) ?? fallbackURL)
        add("Zone", d["zone"] as? String)
        if let tags = d["tags"] as? [String], !tags.isEmpty {
            add("Tags", tags.joined(separator: ", "))
        }

        if let desc = d["description"] as? String, !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("")
            lines.append("Description:")
            lines.append(desc.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        if let chapters = d["chapters"] as? [[String: Any]], !chapters.isEmpty {
            lines.append("")
            lines.append("Chapters:")
            for c in chapters {
                let from = (c["from"] as? Double).map(Int.init) ?? (c["from"] as? Int) ?? 0
                let title = (c["title"] as? String) ?? ""
                if !title.isEmpty {
                    lines.append("[\(VideoDigestHelper.formatClock(from))] \(title)")
                }
            }
        }

        if let sub = d["subtitle"] as? [String: Any],
           let segments = sub["segments"] as? [[String: Any]],
           !segments.isEmpty {
            lines.append("")
            lines.append("Transcript:")
            for s in segments {
                let from = (s["from"] as? Double).map(Int.init) ?? (s["from"] as? Int) ?? 0
                let content = (s["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !content.isEmpty {
                    lines.append("[\(VideoDigestHelper.formatClock(from))] \(content)")
                }
            }
        } else if let text = d["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("")
            lines.append("Page text:")
            lines.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        if let comments = d["comments"] as? [[String: Any]], !comments.isEmpty {
            lines.append("")
            lines.append("Comments:")
            for c in comments.prefix(10) {
                let uname = (c["uname"] as? String) ?? "网友"
                let likes = (c["like"] as? Int) ?? 0
                let msg = (c["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !msg.isEmpty {
                    lines.append("- \(uname) (\(likes) likes): \(msg)")
                }
            }
        }

        return lines.joined(separator: "\n")
    }
}

/// Keeps a single idle client WebSocket open to the shared `moondigest-mcp --hub` so the hub
/// stays alive while Vesper is running (instead of auto-exiting after 10 idle minutes) and yields
/// cleanly if a newer `moondigest-mcp` requests hub replacement.
private actor MoonDigestHubKeepAlive {
    static let shared = MoonDigestHubKeepAlive()

    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var listenLoop: Task<Void, Never>?

    func connectIfNeeded() async {
        guard task == nil else { return }
        let config = URLSessionConfiguration.ephemeral
        let s = URLSession(configuration: config)
        let ws = s.webSocketTask(with: URL(string: "ws://127.0.0.1:47823/client")!)
        self.session = s
        self.task = ws
        ws.resume()

        let hello = #"{"type":"hello","build":{"version":"0.2.0","mtime":0}}"#
        try? await ws.send(.string(hello))

        listenLoop = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    _ = try await ws.receive()
                } catch {
                    break
                }
            }
            await self?.disconnect()
        }
    }

    private func disconnect() {
        listenLoop?.cancel()
        listenLoop = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }
}
