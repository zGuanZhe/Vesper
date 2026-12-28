import AppKit
import SwiftUI

struct IMEComposerTextView: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onSubmit: () -> Void
    var onBranchSubmit: () -> Void = {}
    var focusWindowID: UUID
    @Binding var measuredHeight: CGFloat

    static let minHeight: CGFloat = 22
    static let maxHeight: CGFloat = 88

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = ComposerNSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let textView = ComposerNSTextView()
        textView.delegate = context.coordinator
        textView.onSubmit = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onSubmit()
        }
        textView.onBranchSubmit = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onBranchSubmit()
        }
        textView.drawsBackground = false
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.allowsUndo = true
        textView.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        textView.textColor = NSColor.labelColor
        textView.insertionPointColor = NSColor.controlAccentColor
        textView.textContainerInset = NSSize(width: 0, height: 3)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.placeholderString = placeholder

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.installFocusObserver()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? ComposerNSTextView else { return }
        if textView.placeholderString != placeholder {
            textView.placeholderString = placeholder
            textView.needsDisplay = true
        }
        if !textView.hasMarkedText(), textView.string != text {
            context.coordinator.isUpdatingProgrammatically = true
            textView.string = text
            context.coordinator.isUpdatingProgrammatically = false
            textView.needsDisplay = true
            context.coordinator.recalculateHeight()
        }
        scrollView.hasVerticalScroller = measuredHeight >= Self.maxHeight - 1
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: IMEComposerTextView
        weak var textView: ComposerNSTextView?
        var isUpdatingProgrammatically = false
        private nonisolated(unsafe) var focusObserver: NSObjectProtocol?

        init(parent: IMEComposerTextView) {
            self.parent = parent
        }

        deinit {
            if let focusObserver {
                NotificationCenter.default.removeObserver(focusObserver)
            }
        }

        func installFocusObserver() {
            focusObserver = NotificationCenter.default.addObserver(
                forName: .vesperFocusComposer,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                let targetID = notification.object as? UUID
                MainActor.assumeIsolated {
                    guard let self, let textView = self.textView, let window = textView.window else { return }
                    if let targetID, targetID != self.parent.focusWindowID {
                        return
                    }
                    guard window.isVisible else { return }
                    if !window.isKeyWindow {
                        window.makeKeyAndOrderFront(nil)
                    }
                    window.makeFirstResponder(textView)
                }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingProgrammatically, let textView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
            textView.needsDisplay = true
            recalculateHeight()
        }

        func recalculateHeight() {
            guard let textView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else { return }
            layoutManager.ensureLayout(for: textContainer)
            let used = layoutManager.usedRect(for: textContainer).height
            let padded = used + textView.textContainerInset.height * 2
            let clamped = min(max(ceil(padded), IMEComposerTextView.minHeight), IMEComposerTextView.maxHeight)
            if abs(parent.measuredHeight - clamped) > 0.5 {
                Task { @MainActor [weak self] in
                    self?.parent.measuredHeight = clamped
                }
            }
        }
    }
}

final class ComposerNSScrollView: NSScrollView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let window, !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
        }
        if let doc = documentView {
            window?.makeFirstResponder(doc)
        }
        super.mouseDown(with: event)
    }
}

final class ComposerNSTextView: NSTextView {
    var placeholderString: String = ""
    var onSubmit: (() -> Void)?
    var onBranchSubmit: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let window, !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
        }
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !hasMarkedText() && !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 13.5),
                .foregroundColor: NSColor.placeholderTextColor
            ]
            let inset = textContainerInset
            let rect = NSRect(
                x: inset.width + (textContainer?.lineFragmentPadding ?? 0),
                y: inset.height,
                width: max(0, bounds.width - inset.width * 2),
                height: max(0, bounds.height - inset.height * 2)
            )
            placeholderString.draw(in: rect, withAttributes: attrs)
        }
    }

    override func keyDown(with event: NSEvent) {
        // Never intercept Return/Enter while an IME (e.g., DoubaoIME) is composing candidates.
        if (event.keyCode == 36 || event.keyCode == 76), !hasMarkedText() {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.contains(.shift) {
                insertNewline(nil)
                return
            }
            if flags.contains(.command), flags.intersection([.option, .control]).isEmpty {
                onBranchSubmit?()
                return
            }
            if flags.intersection([.command, .option, .control]).isEmpty {
                onSubmit?()
                return
            }
        }
        super.keyDown(with: event)
    }
}
