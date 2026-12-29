import Foundation
import Observation
import VesperCore

@MainActor
@Observable
final class ScreenCanvasViewModel {
    var activeTool: CanvasTool = .pen
    var activeColor: CanvasColorPreset = .amethyst
    var penWidth: Double = 3.6
    var textFontSize: Double = 20.0
    var isPassThrough: Bool = false
    var isSnippingPin: Bool = false
    var canUndo: Bool = false
    var canRestoreLastPin: Bool = false
    var hasInk: Bool = false
    var showHintBanner: Bool = true
    var inkVisualState: TrackpadInkVisualState = .hovering
    var isCapturingForHiyori: Bool = false
    var isSavingSnapshot: Bool = false
    var toastMessage: String?
    var toastFileURL: URL?

    var onSelectTool: ((CanvasTool) -> Void)?
    var onSelectColor: ((CanvasColorPreset) -> Void)?
    var onTogglePassThrough: (() -> Void)?
    var onToggleSnipMode: (() -> Void)?
    var onRestoreLastPin: (() -> Void)?
    var onUndo: (() -> Void)?
    var onClear: (() -> Void)?
    var onSaveSnapshot: (() -> Void)?
    var onRevealToastFile: (() -> Void)?
    var onAskHiyori: (() -> Void)?
    var onClose: (() -> Void)?

    func sync(from document: ScreenCanvasDocument, canRestoreLastPin: Bool, now: Double) {
        activeTool = document.activeTool
        activeColor = document.activeColor
        penWidth = document.penWidth
        textFontSize = document.textFontSize
        isPassThrough = document.isPassThrough
        canUndo = document.canUndo
        self.canRestoreLastPin = canRestoreLastPin
        hasInk = document.hasVisibleInk(at: now)
        if hasInk && showHintBanner {
            showHintBanner = false
        }
    }
}
