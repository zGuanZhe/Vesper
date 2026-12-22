import Foundation

public enum CardDisplayPhase: String, Sendable, Equatable {
    case hidden
    case ready
    case contextAttached
    case streaming
    case conversing
}

public enum EscapeOutcome: Sendable, Equatable {
    case cancelStreaming
    case clearComposer
    case clearSubSelection
    case clearAttachment
    case dismiss
}

public enum CardEscapePolicy {
    public static func resolve(
        isStreaming: Bool,
        composerText: String,
        hasSubSelection: Bool,
        hasAttachment: Bool = false
    ) -> EscapeOutcome {
        if isStreaming {
            return .cancelStreaming
        }
        if !composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .clearComposer
        }
        if hasSubSelection {
            return .clearSubSelection
        }
        if hasAttachment {
            return .clearAttachment
        }
        return .dismiss
    }
}
