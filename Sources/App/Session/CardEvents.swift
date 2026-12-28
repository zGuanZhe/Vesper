import Foundation
import VesperCore

struct TurnCompletionInfo: Sendable {
    let durationSeconds: TimeInterval
    let backend: ChatBackendKind
    let wasSubstantive: Bool
    let actionTag: String?
}

/// Typed command seam from `CardSessionCoordinator` upward to window/workspace controllers.
/// Replaces scattered per-action closures so adding new card tools stays localized to one switch.
enum CardWindowAction {
    case dismiss
    case focusComposer
    case openSettings
    case pinChanged(Bool)
    case spawnBranch(BranchLaunchRequest)
    case captureOCR
    case toggleAutoScreen
    case toggleScreenCanvas
    case snipToPin
}

/// Typed companion & voice event seam emitted by active card sessions and aggregated by `CardWorkspaceManager`.
enum CompanionSessionEvent {
    case streamingChanged(Bool)
    case assistantDelta(String)
    case mood(CompanionMood)
    case nudge(String)
    case assistantFinished
    case turnCompleted(TurnCompletionInfo)
    case speechTurnBegan(actionTag: String?)
    case speechDelta(String, actionTag: String?)
    case speechTurnFinished(actionTag: String?)
    case bargeIn
}

/// Typed app-level seam emitted by `CardWorkspaceManager` to `AppDelegate`.
enum WorkspaceAction {
    case openSettings
    case cardVisibilityChanged(Bool)
    case toggleScreenCanvas
    case snipToPin
}
