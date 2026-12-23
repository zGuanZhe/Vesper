import Foundation
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let openVesper = Self("openVesper", initial: .init(.a, modifiers: .option))
    static let dismissAllCards = Self("dismissAllCards", initial: .init(.d, modifiers: .option))
    static let captureOCR = Self("captureOCR", initial: .init(.s, modifiers: .option))
    static let captureFullScreen = Self("captureFullScreen")
    #if DEBUG
    static let debugTuner = Self("debugTuner", initial: .init(.d, modifiers: [.option, .shift]))
    #endif
}

@MainActor
final class HotkeyController {
    var onOpenVesper: (() -> Void)?
    var onDismissAllCards: (() -> Void)?
    var onCaptureOCR: (() -> Void)?
    var onCaptureFullScreen: (() -> Void)?
    #if DEBUG
    var onToggleDebugTuner: (() -> Void)?
    #endif

    func register() {
        KeyboardShortcuts.onKeyDown(for: .openVesper) { [weak self] in
            Task { @MainActor in
                self?.onOpenVesper?()
            }
        }
        KeyboardShortcuts.onKeyDown(for: .dismissAllCards) { [weak self] in
            Task { @MainActor in
                self?.onDismissAllCards?()
            }
        }
        KeyboardShortcuts.onKeyUp(for: .captureOCR) { [weak self] in
            Task { @MainActor in
                self?.onCaptureOCR?()
            }
        }
        KeyboardShortcuts.onKeyUp(for: .captureFullScreen) { [weak self] in
            Task { @MainActor in
                self?.onCaptureFullScreen?()
            }
        }
        #if DEBUG
        KeyboardShortcuts.onKeyDown(for: .debugTuner) { [weak self] in
            Task { @MainActor in
                self?.onToggleDebugTuner?()
            }
        }
        #endif
    }
}
