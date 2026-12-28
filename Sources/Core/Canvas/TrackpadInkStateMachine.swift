import CoreGraphics
import Foundation

/// High-level drawing actions emitted by `TrackpadInkStateMachine`.
public enum TrackpadInkAction: Sendable, Equatable {
    case none
    case beginStroke(point: CGPoint, pressure: Double?)
    case extendStroke(point: CGPoint, pressure: Double?)
    case endStroke
    case cancelStroke
}

/// Visual hint for the on-screen pen cursor ring.
public enum TrackpadInkVisualState: Sendable, Equatable {
    case hovering
    case armedForDoubleTap
    case inking
}

/// Pure, deterministic state machine that turns MacBook indirect trackpad touches (`NSTouch`),
/// hold-key inking (`Space`), and standard mouse click-drag into one seamless zero-click drawing
/// experience — specifically implementing Windows Precision Touchpad style "Double-Tap & Glide"
/// (light tap -> light second touch held down -> glide to draw -> instant 0ms lift to end)
/// without enabling any global macOS accessibility drag lock.
public struct TrackpadInkStateMachine: Sendable {
    public struct Config: Sendable {
        /// Maximum duration of the first light tap before lifting (seconds).
        public var maxFirstTapDuration: Double = 0.26
        /// Maximum normalized trackpad movement during the first tap (`0..1` trackpad units).
        public var maxFirstTapNormDrift: Double = 0.075
        /// Maximum gap between first tap lift and second touch down (seconds).
        public var doubleTapWindow: Double = 0.36
        /// Maximum normalized trackpad distance between first tap and second touch (`0..1`).
        public var maxSecondTapNormDistance: Double = 0.24
        /// Suppresses synthetic `Clicking=1` macOS single-tap mouse clicks occurring right after lift.
        public var syntheticClickEchoWindow: Double = 0.12
        /// Minimum pointer travel (in points) before a regular `mouseDown` commits as a drag stroke.
        public var mouseDragThreshold: Double = 1.8

        public init() {}
    }

    private enum Mode: Equatable {
        case idle
        case firstTouchDown(startTime: Double, startNorm: CGPoint, maxDrift: Double)
        case armedForSecondTouch(liftTime: Double, liftNorm: CGPoint)
        case touchInking
        case spaceInking
        case pendingMouseClick(startPoint: CGPoint, startTime: Double, pressure: Double?)
        case mouseInking
    }

    public let config: Config
    private var mode: Mode = .idle
    private var lastLightTapLiftTime: Double = -10.0

    public init(config: Config = Config()) {
        self.config = config
    }

    public var isInking: Bool {
        switch mode {
        case .touchInking, .spaceInking, .mouseInking:
            return true
        default:
            return false
        }
    }

    public var visualState: TrackpadInkVisualState {
        switch mode {
        case .touchInking, .spaceInking, .mouseInking:
            return .inking
        case .armedForSecondTouch:
            return .armedForDoubleTap
        case .idle, .firstTouchDown, .pendingMouseClick:
            return .hovering
        }
    }

    public mutating func reset() -> TrackpadInkAction {
        let wasInking = isInking
        mode = .idle
        lastLightTapLiftTime = -10.0
        return wasInking ? .endStroke : .none
    }

    // MARK: - Indirect Trackpad Touch Events

    public mutating func handleTouchesBegan(
        activeTouchCount: Int,
        normalizedPoint: CGPoint?,
        cursorPoint: CGPoint,
        timestamp: Double
    ) -> TrackpadInkAction {
        // Multi-finger touch (2+ fingers) cancels single-finger tap arming and cleanly closes
        // any active touch stroke so scrolling or TrackpadMini gestures never draw jump lines.
        if activeTouchCount != 1 {
            if case .touchInking = mode {
                mode = .idle
                return .endStroke
            }
            if case .firstTouchDown = mode { mode = .idle }
            if case .armedForSecondTouch = mode { mode = .idle }
            return .none
        }

        guard let norm = normalizedPoint else { return .none }

        switch mode {
        case .spaceInking, .mouseInking:
            return .none

        case .armedForSecondTouch(let liftTime, let liftNorm):
            let dt = timestamp - liftTime
            let dist = hypot(Double(norm.x - liftNorm.x), Double(norm.y - liftNorm.y))
            if dt >= 0, dt <= config.doubleTapWindow, dist <= config.maxSecondTapNormDistance {
                mode = .touchInking
                return .beginStroke(point: cursorPoint, pressure: nil)
            } else {
                mode = .firstTouchDown(startTime: timestamp, startNorm: norm, maxDrift: 0)
                return .none
            }

        case .idle, .firstTouchDown, .pendingMouseClick:
            mode = .firstTouchDown(startTime: timestamp, startNorm: norm, maxDrift: 0)
            return .none

        case .touchInking:
            return .none
        }
    }

    public mutating func handleTouchesMoved(
        activeTouchCount: Int,
        normalizedPoint: CGPoint?,
        cursorPoint: CGPoint,
        timestamp: Double
    ) -> TrackpadInkAction {
        if activeTouchCount != 1 {
            if case .touchInking = mode {
                mode = .idle
                return .endStroke
            }
            if case .firstTouchDown = mode { mode = .idle }
            return .none
        }

        switch mode {
        case .firstTouchDown(let startTime, let startNorm, let maxDrift):
            guard let norm = normalizedPoint else { return .none }
            let drift = hypot(Double(norm.x - startNorm.x), Double(norm.y - startNorm.y))
            let newMax = max(maxDrift, drift)
            if newMax > config.maxFirstTapNormDrift || (timestamp - startTime) > config.maxFirstTapDuration {
                // Normal cursor gliding — not a tap.
                mode = .idle
            } else {
                mode = .firstTouchDown(startTime: startTime, startNorm: startNorm, maxDrift: newMax)
            }
            return .none

        case .touchInking:
            // Let `handleMouseMoved` serve as the single canonical cursor coordinate source
            // during touch inking so we never mix out-of-phase timestamps or double-sample points.
            return .none

        default:
            return .none
        }
    }

    public mutating func handleTouchesEnded(
        remainingTouchCount: Int,
        lastNormalizedPoint: CGPoint?,
        timestamp: Double
    ) -> TrackpadInkAction {
        switch mode {
        case .touchInking:
            if remainingTouchCount == 0 {
                mode = .idle
                return .endStroke
            }
            return .none

        case .firstTouchDown(let startTime, let startNorm, let maxDrift):
            guard remainingTouchCount == 0 else {
                mode = .idle
                return .none
            }
            let duration = timestamp - startTime
            if duration >= 0,
               duration <= config.maxFirstTapDuration,
               maxDrift <= config.maxFirstTapNormDrift {
                let liftNorm = lastNormalizedPoint ?? startNorm
                mode = .armedForSecondTouch(liftTime: timestamp, liftNorm: liftNorm)
                lastLightTapLiftTime = timestamp
            } else {
                mode = .idle
            }
            return .none

        default:
            return .none
        }
    }

    public mutating func handleTouchesCancelled() -> TrackpadInkAction {
        switch mode {
        case .touchInking:
            mode = .idle
            return .endStroke
        case .firstTouchDown, .armedForSecondTouch:
            mode = .idle
            return .none
        default:
            return .none
        }
    }

    // MARK: - Pointer Motion (Cursor Coordinates)

    public mutating func handleMouseMoved(cursorPoint: CGPoint, timestamp: Double) -> TrackpadInkAction {
        switch mode {
        case .touchInking, .spaceInking:
            return .extendStroke(point: cursorPoint, pressure: nil)
        case .armedForSecondTouch(let liftTime, _):
            if timestamp - liftTime > config.doubleTapWindow {
                mode = .idle
            }
            return .none
        default:
            return .none
        }
    }

    // MARK: - Hold-Space-to-Ink (High-Frequency Formula Writing Booster)

    public mutating func handleSpaceKeyDown(cursorPoint: CGPoint) -> TrackpadInkAction {
        switch mode {
        case .spaceInking:
            return .none
        case .touchInking, .mouseInking:
            return .none
        default:
            mode = .spaceInking
            return .beginStroke(point: cursorPoint, pressure: nil)
        }
    }

    public mutating func handleSpaceKeyUp() -> TrackpadInkAction {
        guard case .spaceInking = mode else { return .none }
        mode = .idle
        return .endStroke
    }

    // MARK: - Standard Physical Click / External Mouse

    public mutating func handleMouseDown(
        cursorPoint: CGPoint,
        pressure: Double?,
        timestamp: Double
    ) -> TrackpadInkAction {
        // Ignore synthetic `Clicking=1` tap-to-click echoes while we are armed for double-tap
        // or already in touchInking / spaceInking.
        switch mode {
        case .touchInking, .spaceInking:
            return .none
        case .armedForSecondTouch:
            if (timestamp - lastLightTapLiftTime) <= config.syntheticClickEchoWindow {
                return .none
            }
        default:
            if (timestamp - lastLightTapLiftTime) <= config.syntheticClickEchoWindow,
               (pressure ?? 0) < 0.05 {
                return .none
            }
        }

        mode = .pendingMouseClick(startPoint: cursorPoint, startTime: timestamp, pressure: pressure)
        return .none
    }

    public mutating func handleMouseDragged(
        cursorPoint: CGPoint,
        pressure: Double?
    ) -> TrackpadInkAction {
        switch mode {
        case .pendingMouseClick(let startPoint, _, let startPressure):
            let dist = hypot(Double(cursorPoint.x - startPoint.x), Double(cursorPoint.y - startPoint.y))
            if dist >= config.mouseDragThreshold {
                mode = .mouseInking
                return .beginStroke(point: startPoint, pressure: startPressure ?? pressure)
            }
            return .none
        case .mouseInking:
            return .extendStroke(point: cursorPoint, pressure: pressure)
        case .touchInking, .spaceInking:
            return .extendStroke(point: cursorPoint, pressure: pressure)
        default:
            return .none
        }
    }

    public mutating func handleMouseUp(cursorPoint: CGPoint, timestamp: Double) -> TrackpadInkAction {
        switch mode {
        case .mouseInking:
            mode = .idle
            return .endStroke
        case .pendingMouseClick(let startPoint, _, let pressure):
            mode = .idle
            // Stamp an intentional dot only when it wasn't a light Tap-to-Click echo.
            if (timestamp - lastLightTapLiftTime) > config.syntheticClickEchoWindow,
               (pressure ?? 0.5) >= 0.05 {
                return .beginStroke(point: startPoint, pressure: pressure)
            }
            return .none
        default:
            return .none
        }
    }
}
