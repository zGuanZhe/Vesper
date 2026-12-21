import Foundation
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let openGlint = Self("openGlint", initial: .init(.a, modifiers: .option))
    static let captureOCR = Self("captureOCR", initial: .init(.s, modifiers: .option))
}

@MainActor
final class HotkeyController {
    var onOpenGlint: (() -> Void)?
    var onCaptureOCR: (() -> Void)?

    func register() {
        KeyboardShortcuts.onKeyDown(for: .openGlint) { [weak self] in
            Task { @MainActor in
                self?.onOpenGlint?()
            }
        }
        KeyboardShortcuts.onKeyUp(for: .captureOCR) { [weak self] in
            Task { @MainActor in
                self?.onCaptureOCR?()
            }
        }
    }
}
