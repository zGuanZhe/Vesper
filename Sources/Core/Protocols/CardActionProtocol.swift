import Foundation

public struct CardContextSnapshot: Sendable, Equatable {
    public let context: CapturedContext?
    public let subSelection: SubSelection?
    public let latestAnswerText: String?
    public let isStreaming: Bool

    public init(
        context: CapturedContext?,
        subSelection: SubSelection?,
        latestAnswerText: String?,
        isStreaming: Bool
    ) {
        self.context = context
        self.subSelection = subSelection
        self.latestAnswerText = latestAnswerText
        self.isStreaming = isStreaming
    }

    public var primaryText: String? {
        if let sub = subSelection, !sub.text.isEmpty {
            return sub.text
        }
        if let text = context?.trimmedText, !text.isEmpty {
            return text
        }
        if let answer = latestAnswerText?.trimmingCharacters(in: .whitespacesAndNewlines), !answer.isEmpty {
            return answer
        }
        return nil
    }

    public var hasPrimaryText: Bool {
        primaryText != nil
    }
}

public enum CardActionCommand: Sendable, Equatable {
    case copy(String)
    case runPrompt(displayLabel: String, actionTag: String, prompt: String, attachedQuote: String?, modelOverride: String?)
}

public protocol CardActionProtocol: Sendable, Identifiable {
    var id: String { get }
    var title: String { get }
    var systemImage: String { get }
    var preferredModelOverride: String? { get }
    func isAvailable(for snapshot: CardContextSnapshot) -> Bool
    func makeCommand(for snapshot: CardContextSnapshot, settings: AppSettings) -> CardActionCommand?
}
