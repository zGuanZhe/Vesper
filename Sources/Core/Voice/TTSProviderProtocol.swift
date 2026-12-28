import Foundation

public enum TTSError: LocalizedError, Sendable {
    case disabled
    case emptyText
    case invalidEndpoint
    case providerUnavailable(String)
    case httpError(Int, String)
    case synthesisFailed(String)

    public var errorDescription: String? {
        switch self {
        case .disabled: return "语音播报当前处于静音状态。"
        case .emptyText: return "没有可朗读的文本。"
        case .invalidEndpoint: return "TTS 接口地址无效。"
        case .providerUnavailable(let msg): return msg
        case .httpError(let code, let body): return "TTS HTTP \(code)：\(body)"
        case .synthesisFailed(let msg): return "语音合成失败：\(msg)"
        }
    }
}

public struct TTSAudioClip: Sendable {
    public let data: Data
    public let fileExtension: String

    public init(data: Data, fileExtension: String) {
        self.data = data
        self.fileExtension = fileExtension
    }
}

/// Pluggable TTS synthesis protocol supporting zero-RAM cloud neural voices (Edge-TTS),
/// OpenAI-compatible `/v1/audio/speech` (including local `mlx-audio` Qwen3-TTS 0.6B), and offline macOS `say`.
public protocol TTSProviderProtocol: Sendable {
    func synthesize(text: String, settings: AppSettings, apiKey: String) async throws -> TTSAudioClip
}

/// Zero-local-RAM neural TTS via cached `uvx --from edge-tts edge-tts` (defaults to `zh-CN-XiaoyiNeural`).
public struct EdgeTTSProvider: TTSProviderProtocol {
    public init() {}

    public func synthesize(text: String, settings: AppSettings, apiKey: String) async throws -> TTSAudioClip {
        _ = apiKey
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw TTSError.emptyText }

        guard let uvxPath = Self.findExecutable(named: "uvx") ?? Self.findExecutable(named: "edge-tts") else {
            throw TTSError.providerUnavailable("未找到 uvx 或 edge-tts，可切换到系统离线语音或安装 uv。")
        }

        let voice = settings.ttsVoice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? AppSettings.defaultTTSVoice
            : settings.ttsVoice.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveRate = min(max(settings.ttsSpeechRate, 0.7), 1.4) * 0.92
        let ratePercent = Int(round((effectiveRate - 1.0) * 100))
        let rateArg = ratePercent >= 0 ? "+\(ratePercent)%" : "\(ratePercent)%"

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-tts-\(UUID().uuidString).mp3")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let args: [String]
        if uvxPath.hasSuffix("/edge-tts") {
            args = ["--voice", voice, "--rate=\(rateArg)", "--text", cleaned, "--write-media", tmpURL.path]
        } else {
            args = ["--from", "edge-tts", "edge-tts", "--voice", voice, "--rate=\(rateArg)", "--text", cleaned, "--write-media", tmpURL.path]
        }

        try await Self.runProcess(executable: uvxPath, arguments: args)
        let data = try Data(contentsOf: tmpURL)
        guard !data.isEmpty else {
            throw TTSError.synthesisFailed("Edge-TTS 返回了空音频。")
        }
        return TTSAudioClip(data: data, fileExtension: "mp3")
    }

    static func findExecutable(named name: String) -> String? {
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "\(NSHomeDirectory())/.local/bin/\(name)",
            "/usr/bin/\(name)"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    static func runProcess(executable: String, arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: executable)
            proc.arguments = arguments
            let errPipe = Pipe()
            proc.standardError = errPipe
            proc.standardOutput = FileHandle.nullDevice

            var env = ProcessInfo.processInfo.environment
            let extraPath = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin"
            env["PATH"] = extraPath + ":" + (env["PATH"] ?? "/usr/bin:/bin")
            proc.environment = env

            proc.terminationHandler = { finished in
                if finished.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "exit \(finished.terminationStatus)"
                    continuation.resume(throwing: TTSError.synthesisFailed(msg))
                }
            }
            do {
                try proc.run()
            } catch {
                continuation.resume(throwing: TTSError.synthesisFailed(error.localizedDescription))
            }
        }
    }
}

/// OpenAI-compatible `/v1/audio/speech` provider — works with local `mlx-audio` Qwen3-TTS 0.6B server,
/// New API / One API audio channels, MiniMax, and OpenAI TTS.
public struct OpenAISpeechTTSProvider: TTSProviderProtocol {
    public init() {}

    public func synthesize(text: String, settings: AppSettings, apiKey: String) async throws -> TTSAudioClip {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw TTSError.emptyText }

        let rawBase = settings.ttsSpeechBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = rawBase.isEmpty ? settings.baseURL.trimmingCharacters(in: .whitespacesAndNewlines) : rawBase
        let normalized = base.hasSuffix("/") ? String(base.dropLast()) : base
        let urlString = normalized.hasSuffix("/audio/speech") ? normalized : "\(normalized)/audio/speech"
        guard let url = URL(string: urlString) else {
            throw TTSError.invalidEndpoint
        }

        let model = settings.ttsSpeechModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let voice = settings.ttsVoice.trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyObj: [String: Any] = [
            "model": model.isEmpty ? AppSettings.defaultTTSSpeechModel : model,
            "voice": voice.isEmpty ? "alloy" : voice,
            "input": cleaned,
            "response_format": "mp3",
            "speed": min(max(settings.ttsSpeechRate, 0.7), 1.4)
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let preview = String(data: data.prefix(240), encoding: .utf8) ?? ""
            throw TTSError.httpError(http.statusCode, preview)
        }
        guard !data.isEmpty else {
            throw TTSError.synthesisFailed("接口返回了空音频。")
        }
        return TTSAudioClip(data: data, fileExtension: "mp3")
    }
}

/// 100% offline fallback using macOS native `/usr/bin/say` rendered to M4A so it still feeds real audio lip-sync.
public struct SystemSayTTSProvider: TTSProviderProtocol {
    public init() {}

    public func synthesize(text: String, settings: AppSettings, apiKey: String) async throws -> TTSAudioClip {
        _ = apiKey
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw TTSError.emptyText }

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-say-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let voice = Self.resolveSystemVoice(preferred: settings.ttsVoice)
        let wpm = Int(round(168.0 * min(max(settings.ttsSpeechRate, 0.7), 1.4)))
        let args = ["-v", voice, "-r", "\(wpm)", "-o", tmpURL.path, "--data-format=aac", cleaned]
        try await EdgeTTSProvider.runProcess(executable: "/usr/bin/say", arguments: args)

        let data = try Data(contentsOf: tmpURL)
        guard !data.isEmpty else {
            throw TTSError.synthesisFailed("系统语音生成为空。")
        }
        return TTSAudioClip(data: data, fileExtension: "m4a")
    }

    private static func resolveSystemVoice(preferred: String) -> String {
        let trimmed = preferred.trimmingCharacters(in: .whitespacesAndNewlines)
        // If user left an Edge neural voice name selected, map cleanly to macOS Tingting.
        if trimmed.isEmpty || trimmed.contains("Neural") || trimmed == "alloy" || trimmed == "nova" {
            return "Tingting"
        }
        return trimmed
    }
}

public enum TTSProviderFactory {
    public static func makeProvider(for kind: TTSBackendKind) -> (any TTSProviderProtocol)? {
        switch kind {
        case .off: return nil
        case .edgeTTS: return EdgeTTSProvider()
        case .openAISpeech: return OpenAISpeechTTSProvider()
        case .systemVoice: return SystemSayTTSProvider()
        }
    }
}
