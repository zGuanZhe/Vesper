import AppKit
import Foundation
import OSLog
import VesperCore

// MARK: - Local WebSocket Hub & Keep-Alive Client

extension MoonDigestBridge {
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

    static func ensureHubRunning() async -> Bool {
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

    // MARK: - Direct MoonDigest Local WebSocket Hub Protocol (ws://127.0.0.1:47823/client)

    static func fetchVideoViaWebSocket(url: String) async throws -> MoonDigestVideoPayload {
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
}

actor MoonDigestHubKeepAlive {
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
