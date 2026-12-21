import Foundation

public enum MessageRole: String, Sendable, Codable, Equatable {
    case system
    case user
    case assistant
}

public enum ContentPart: Sendable, Equatable {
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

public struct ConversationMessage: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let role: MessageRole
    public var displayText: String
    public var parts: [ContentPart]
    public var reasoning: String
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
        self.actionTag = actionTag
        self.attachedQuote = attachedQuote
        self.usage = usage
        self.isStreaming = isStreaming
        self.errorMessage = errorMessage
        self.createdAt = createdAt
    }

    public var hasReasoning: Bool {
        !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct ChatRequest: Sendable, Equatable {
    public let model: String
    public let systemPrompt: String
    public let messages: [ConversationMessage]
    public let temperature: Double?

    public init(
        model: String,
        systemPrompt: String,
        messages: [ConversationMessage],
        temperature: Double? = nil
    ) {
        self.model = model
        self.systemPrompt = systemPrompt
        self.messages = messages
        self.temperature = temperature
    }
}

public struct ConversationSession: Sendable, Identifiable, Equatable {
    public let id: UUID
    public var context: CapturedContext?
    public var messages: [ConversationMessage]
    public let createdAt: Date
    public var updatedAt: Date
    public var title: String?

    public init(
        id: UUID = UUID(),
        context: CapturedContext? = nil,
        messages: [ConversationMessage] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        title: String? = nil
    ) {
        self.id = id
        self.context = context
        self.messages = messages
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.title = title
    }

    public var hasContent: Bool {
        (context?.hasText ?? false) || (context?.hasImage ?? false) || !messages.isEmpty
    }

    public var latestAssistantMessage: ConversationMessage? {
        messages.last(where: { $0.role == .assistant })
    }
}
