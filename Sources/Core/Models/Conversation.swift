import Foundation

public enum MessageRole: String, Sendable, Codable, Equatable {
    case system
    case user
    case assistant
}

public enum ContentPart: Sendable, Codable, Equatable {
    case text(String)
    case image(data: Data, mimeType: String)
    case quotedSnippet(text: String, surrounding: String?)
}

public struct TokenUsage: Sendable, Codable, Equatable {
    public let promptTokens: Int
    public let completionTokens: Int

    public init(promptTokens: Int, completionTokens: Int) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
    }

    public var totalTokens: Int {
        promptTokens + completionTokens
    }
}

public struct ConversationMessage: Sendable, Identifiable, Codable, Equatable {
    public let id: UUID
    public let role: MessageRole
    public var displayText: String
    public var parts: [ContentPart]
    public var reasoning: String
    public var toolSteps: [ToolActivityEvent]
    public var actionTag: String?
    public var attachedQuote: String?
    public var usage: TokenUsage?
    public var isStreaming: Bool
    public var errorMessage: String?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        role: MessageRole,
        displayText: String,
        parts: [ContentPart]? = nil,
        reasoning: String = "",
        toolSteps: [ToolActivityEvent] = [],
        actionTag: String? = nil,
        attachedQuote: String? = nil,
        usage: TokenUsage? = nil,
        isStreaming: Bool = false,
        errorMessage: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.displayText = displayText
        self.parts = parts ?? [.text(displayText)]
        self.reasoning = reasoning
        self.toolSteps = toolSteps
        self.actionTag = actionTag
        self.attachedQuote = attachedQuote
        self.usage = usage
        self.isStreaming = isStreaming
        self.errorMessage = errorMessage
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.role = try c.decode(MessageRole.self, forKey: .role)
        self.displayText = try c.decode(String.self, forKey: .displayText)
        self.parts = try c.decodeIfPresent([ContentPart].self, forKey: .parts) ?? [.text(displayText)]
        self.reasoning = try c.decodeIfPresent(String.self, forKey: .reasoning) ?? ""
        self.toolSteps = try c.decodeIfPresent([ToolActivityEvent].self, forKey: .toolSteps) ?? []
        self.actionTag = try c.decodeIfPresent(String.self, forKey: .actionTag)
        self.attachedQuote = try c.decodeIfPresent(String.self, forKey: .attachedQuote)
        self.usage = try c.decodeIfPresent(TokenUsage.self, forKey: .usage)
        self.isStreaming = try c.decodeIfPresent(Bool.self, forKey: .isStreaming) ?? false
        self.errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    public var hasReasoning: Bool {
        !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasToolSteps: Bool {
        !toolSteps.isEmpty
    }
}

public struct ChatRequest: Sendable, Equatable {
    public let model: String
    public let systemPrompt: String
    public let messages: [ConversationMessage]
    public let temperature: Double?
    public let externalSessionID: String?
    public let frontmostAppContext: String?

    public init(
        model: String,
        systemPrompt: String,
        messages: [ConversationMessage],
        temperature: Double? = nil,
        externalSessionID: String? = nil,
        frontmostAppContext: String? = nil
    ) {
        self.model = model
        self.systemPrompt = systemPrompt
        self.messages = messages
        self.temperature = temperature
        self.externalSessionID = externalSessionID
        self.frontmostAppContext = frontmostAppContext
    }
}

public struct ConversationSession: Sendable, Identifiable, Codable, Equatable {
    public let id: UUID
    public var context: CapturedContext?
    public var messages: [ConversationMessage]
    public let createdAt: Date
    public var updatedAt: Date
    public var title: String?
    public var backend: ChatBackendKind
    public var externalSessionID: String?
    public var isPinned: Bool
    public var modelID: String?

    public init(
        id: UUID = UUID(),
        context: CapturedContext? = nil,
        messages: [ConversationMessage] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        title: String? = nil,
        backend: ChatBackendKind = .openAICompatible,
        externalSessionID: String? = nil,
        isPinned: Bool = false,
        modelID: String? = nil
    ) {
        self.id = id
        self.context = context
        self.messages = messages
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.title = title
        self.backend = backend
        self.externalSessionID = externalSessionID
        self.isPinned = isPinned
        self.modelID = modelID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.context = try c.decodeIfPresent(CapturedContext.self, forKey: .context)
        self.messages = try c.decodeIfPresent([ConversationMessage].self, forKey: .messages) ?? []
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? self.createdAt
        self.title = try c.decodeIfPresent(String.self, forKey: .title)
        self.backend = try c.decodeIfPresent(ChatBackendKind.self, forKey: .backend) ?? .openAICompatible
        self.externalSessionID = try c.decodeIfPresent(String.self, forKey: .externalSessionID)
        self.isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.modelID = try c.decodeIfPresent(String.self, forKey: .modelID)
    }

    public var hasContent: Bool {
        (context?.hasText ?? false) || (context?.hasImage ?? false) || !messages.isEmpty
    }

    public var latestAssistantMessage: ConversationMessage? {
        messages.last(where: { $0.role == .assistant })
    }

    public var displayTitle: String {
        if let custom = title?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        if let firstUser = messages.first(where: { $0.role == .user })?.displayText.trimmingCharacters(in: .whitespacesAndNewlines),
           !firstUser.isEmpty {
            return firstUser.replacingOccurrences(of: "\n", with: " ")
        }
        if let ctx = context?.trimmedText, !ctx.isEmpty {
            return ctx.replacingOccurrences(of: "\n", with: " ")
        }
        return "未命名对话"
    }

    public func exportAsMarkdown(assistantName: String = "Hiyori") -> String {
        var lines: [String] = []
        lines.append("# \(displayTitle)")
        lines.append("")
        var meta: [String] = ["引擎：\(backend.displayName)"]
        if let modelID, !modelID.isEmpty { meta.append("模型：\(modelID)") }
        if let externalSessionID, !externalSessionID.isEmpty { meta.append("会话 ID：`\(externalSessionID)`") }
        lines.append("> \(meta.joined(separator: " · "))")
        lines.append("")

        if let ctx = context?.trimmedText, !ctx.isEmpty {
            lines.append("## 附着上下文")
            lines.append("")
            for line in ctx.split(separator: "\n", omittingEmptySubsequences: false) {
                lines.append("> \(line)")
            }
            lines.append("")
        }

        for msg in messages where msg.role != .system {
            let speaker = msg.role == .user ? "你" : assistantName
            lines.append("### \(speaker)")
            lines.append("")
            if let quote = msg.attachedQuote, !quote.isEmpty {
                lines.append("> 引用：\(quote.replacingOccurrences(of: "\n", with: " "))")
                lines.append("")
            }
            lines.append(msg.displayText)
            lines.append("")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }
}
