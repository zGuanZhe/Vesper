import Foundation

public enum ChatBackendKind: String, CaseIterable, Sendable, Codable, Identifiable {
    case openAICompatible
    case antigravity

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAICompatible: return "极速网关"
        case .antigravity: return "Antigravity"
        }
    }

    public var shortBadge: String {
        switch self {
        case .openAICompatible: return "网关"
        case .antigravity: return "AGY"
        }
    }
}

public struct ToolActivityEvent: Sendable, Codable, Equatable, Identifiable {
    public enum State: String, Sendable, Codable, Equatable {
        case running
        case done
        case error
    }

    public let id: String
    public let toolName: String
    public let title: String
    public let isComputerUse: Bool
    public let state: State
    public let durationSeconds: Double?
    public let screenshotPath: String?

    public init(
        id: String,
        toolName: String,
        title: String,
        isComputerUse: Bool,
        state: State,
        durationSeconds: Double? = nil,
        screenshotPath: String? = nil
    ) {
        self.id = id
        self.toolName = toolName
        self.title = title
        self.isComputerUse = isComputerUse
        self.state = state
        self.durationSeconds = durationSeconds
        self.screenshotPath = screenshotPath
    }
}

public enum StreamEvent: Sendable, Equatable {
    case reasoningDelta(String)
    case contentDelta(String)
    case toolActivity(ToolActivityEvent)
    case externalSessionID(String)
    case usage(TokenUsage)
    case finished
}

public struct ModelDescriptor: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let created: Int?

    public init(id: String, displayName: String? = nil, created: Int? = nil) {
        self.id = id
        self.displayName = displayName ?? id
        self.created = created
    }
}

public enum AIError: Error, LocalizedError, Sendable, Equatable {
    case invalidURL(String)
    case missingAPIKey
    case invalidResponse
    case httpStatus(Int, String?)
    case emptyResponse
    case cancelled
    case cliUnavailable(String)
    case providerMessage(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "网关地址无效：\(raw)"
        case .missingAPIKey:
            return "尚未配置 API Key，请在设置中填写。"
        case .invalidResponse:
            return "服务端返回了无法解析的响应。"
        case .httpStatus(let code, let snippet):
            if code == 401 || code == 403 {
                return "鉴权失败（HTTP \(code)），请检查设置中的 API Key。"
            }
            if code == 429 {
                return "请求被限流或额度耗尽（HTTP 429）。\(snippet.map { "\n\($0)" } ?? "")"
            }
            if code == 503 {
                return "上游暂时没有可用渠道（HTTP 503）。\(snippet.map { "\n\($0)" } ?? "")"
            }
            if let snippet, !snippet.isEmpty {
                return "请求失败（HTTP \(code)）：\(snippet)"
            }
            return "请求失败（HTTP \(code)）。"
        case .emptyResponse:
            return "模型没有返回有效内容。"
        case .cancelled:
            return "已停止生成。"
        case .cliUnavailable(let path):
            return "未找到 Antigravity CLI：\(path)"
        case .providerMessage(let message):
            return message
        }
    }
}

public protocol AIProviderProtocol: Sendable {
    var id: String { get }
    var displayName: String { get }
    func stream(request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error>
    func listModels() async throws -> [ModelDescriptor]
}
