import AppKit
import SwiftUI
import GlintCore

final class GlassCardPanel: NSPanel {
    let glassView = NSGlassEffectView()
    private let containerView = NSView()
    private nonisolated(unsafe) var localMouseUpMonitor: Any?
    private nonisolated(unsafe) var localMouseDownMonitor: Any?
    private nonisolated(unsafe) var localKeyDownMonitor: Any?
    private var lastMouseDownPoint: CGPoint?

    var onBodySelectionMouseUp: (() -> Void)?
    var onEscapePressed: (() -> Bool)?
    var onCommandShortcut: ((KeyEquivalentShortcut) -> Bool)?

    enum KeyEquivalentShortcut {
        case newChat
        case togglePin
        case copyContext
        case openSettings
        case undoRestore
    }

    init<Content: View>(contentRect: NSRect, rootView: Content) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .none

        let hostingView = NSHostingView(rootView: rootView)
        // Prevent SwiftUI intrinsic sizing from fighting AppKit animated frame transitions.
        hostingView.sizingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = false

        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = NSColor.clear.cgColor

        glassView.style = .clear
        glassView.cornerRadius = GlassTokens.outerCornerRadius
        glassView.tintColor = nil
        if #available(macOS 27.0, *) {
            glassView.effectIsInteractive = true
        }
        glassView.translatesAutoresizingMaskIntoConstraints = false
        glassView.contentView = hostingView

        containerView.addSubview(glassView)
        NSLayoutConstraint.activate([
            glassView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            glassView.topAnchor.constraint(equalTo: containerView.topAnchor),
            glassView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),

            hostingView.leadingAnchor.constraint(equalTo: glassView.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: glassView.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: glassView.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: glassView.bottomAnchor)
        ])

        contentView = containerView
        installLocalMonitors()
    }

    deinit {
        if let localMouseUpMonitor { NSEvent.removeMonitor(localMouseUpMonitor) }
        if let localMouseDownMonitor { NSEvent.removeMonitor(localMouseDownMonitor) }
        if let localKeyDownMonitor { NSEvent.removeMonitor(localKeyDownMonitor) }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func updateAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system:
            appearance = nil
            glassView.appearance = nil
        case .light:
            let app = NSAppearance(named: .aqua)
            appearance = app
            glassView.appearance = app
        case .dark:
            let app = NSAppearance(named: .darkAqua)
            appearance = app
            glassView.appearance = app
        }
    }

    func setReduceTransparency(_ reduced: Bool) {
        if reduced {
            glassView.isHidden = true
            containerView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            containerView.layer?.cornerRadius = GlassTokens.outerCornerRadius
            containerView.layer?.masksToBounds = true
            if let hosting = glassView.contentView {
                hosting.removeFromSuperview()
                containerView.addSubview(hosting)
                NSLayoutConstraint.activate([
                    hosting.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                    hosting.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
                    hosting.topAnchor.constraint(equalTo: containerView.topAnchor),
                    hosting.bottomAnchor.constraint(equalTo: containerView.bottomAnchor)
                ])
            }
        } else {
            if let hosting = containerView.subviews.first(where: { $0 !== glassView }) {
                hosting.removeFromSuperview()
                glassView.contentView = hosting
                NSLayoutConstraint.activate([
                    hosting.leadingAnchor.constraint(equalTo: glassView.leadingAnchor),
                    hosting.trailingAnchor.constraint(equalTo: glassView.trailingAnchor),
                    hosting.topAnchor.constraint(equalTo: glassView.topAnchor),
                    hosting.bottomAnchor.constraint(equalTo: glassView.bottomAnchor)
                ])
            }
            glassView.isHidden = false
            containerView.layer?.backgroundColor = NSColor.clear.cgColor
            containerView.layer?.cornerRadius = 0
        }
    }

    private func installLocalMonitors() {
        localMouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self, event.window === self else { return event }
            self.lastMouseDownPoint = event.locationInWindow
            return event
        }

        localMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            guard let self, event.window === self else { return event }
            let upPoint = event.locationInWindow
            let downPoint = self.lastMouseDownPoint
            self.lastMouseDownPoint = nil
            var didSelectGesture = event.clickCount >= 2
            if !didSelectGesture, let downPoint {
                let dx = upPoint.x - downPoint.x
                let dy = upPoint.y - downPoint.y
                didSelectGesture = (dx * dx + dy * dy) > 9.0
            }
            if didSelectGesture {
                self.onBodySelectionMouseUp?()
            }
            return event
        }

        localKeyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.window === self else { return event }

            // Escape (keyCode 53) — let active IME candidate bars cancel first.
            if event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                if let textView = self.firstResponder as? NSTextView, textView.hasMarkedText() {
                    return event
                }
                if self.onEscapePressed?() == true {
                    return nil
                }
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option) else {
                return event
            }

            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if flags.contains(.shift) {
                if chars == "c", self.onCommandShortcut?(.copyContext) == true {
                    return nil
                }
                return event
            }

            switch chars {
            case "n":
                if self.onCommandShortcut?(.newChat) == true { return nil }
            case "p":
                if self.onCommandShortcut?(.togglePin) == true { return nil }
            case ",":
                if self.onCommandShortcut?(.openSettings) == true { return nil }
            case "z":
                if self.onCommandShortcut?(.undoRestore) == true { return nil }
            default:
                break
            }
            return event
        }
    }
}
