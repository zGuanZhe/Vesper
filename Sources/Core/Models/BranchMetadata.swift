import Foundation

public struct BranchMetadata: Sendable, Equatable {
    public let parentSessionID: UUID
    public let depth: Int
    public let anchorLabel: String?
    public let inheritedMessages: [ConversationMessage]

    public init(
        parentSessionID: UUID,
        depth: Int,
        anchorLabel: String? = nil,
        inheritedMessages: [ConversationMessage] = []
    ) {
        self.parentSessionID = parentSessionID
        self.depth = max(1, depth)
        self.anchorLabel = anchorLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.inheritedMessages = inheritedMessages
    }

    public var badgeTitle: String {
        depth > 1 ? "分支 \(depth)" : "分支"
    }

    public var inheritedTurnCount: Int {
        inheritedMessages.filter { $0.role == .user }.count
    }
}

public struct BranchLaunchRequest: Sendable {
    public let metadata: BranchMetadata
    public let inheritedContext: CapturedContext?
    public let displayText: String
    public let promptText: String
    public let actionTag: String?
    public let attachedQuote: String?
    public let attachedImage: ImageAttachment?

    public init(
        metadata: BranchMetadata,
        inheritedContext: CapturedContext?,
        displayText: String,
        promptText: String,
        actionTag: String? = nil,
        attachedQuote: String? = nil,
        attachedImage: ImageAttachment? = nil
    ) {
        self.metadata = metadata
        self.inheritedContext = inheritedContext
        self.displayText = displayText
        self.promptText = promptText
        self.actionTag = actionTag
        self.attachedQuote = attachedQuote
        self.attachedImage = attachedImage
    }
}
