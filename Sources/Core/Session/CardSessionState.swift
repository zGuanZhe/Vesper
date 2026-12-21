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
    case dismiss
}

public enum CardEscapePolicy {
    public static func resolve(
        isStreaming: Bool,
        composerText: String,
        hasSubSelection: Bool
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
        return .dismiss
    }
}
