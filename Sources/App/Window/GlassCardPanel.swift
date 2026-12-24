import AppKit
import SwiftUI
import VesperCore

final class GlassCardPanel: NSPanel {
    let materialView = NSVisualEffectView()
    let glassView = NSGlassEffectView()
    private let containerView = NSView()
    private nonisolated(unsafe) var localMouseUpMonitor: Any?
    private nonisolated(unsafe) var localMouseDownMonitor: Any?
    private nonisolated(unsafe) var localKeyDownMonitor: Any?
    private var lastMouseDownPoint: CGPoint?
    private var isReduceTransparency = false

    var onBodySelectionMouseUp: (() -> Void)?
    var onEscapePressed: (() -> Bool)?
    var onCommandShortcut: ((KeyEquivalentShortcut) -> Bool)?

    enum KeyEquivalentShortcut {
        case newChat
        case togglePin
        case copyContext
        case openSettings
        case undoRestore
        case attachFullScreen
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
        // NSGlassEffectView renders its own native Liquid Glass edge & soft elevation on macOS 26/27;
        // AppKit's window shadow adds a dark bezel outline around curved glass edges.
        hasShadow = false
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

        materialView.blendingMode = .behindWindow
        materialView.state = .active
        materialView.wantsLayer = true
        materialView.layer?.cornerCurve = .continuous
        materialView.layer?.masksToBounds = true
        materialView.translatesAutoresizingMaskIntoConstraints = false

        glassView.translatesAutoresizingMaskIntoConstraints = false
        glassView.wantsLayer = true
        glassView.layer?.borderWidth = 0
        glassView.layer?.borderColor = nil
        glassView.contentView = hostingView

        containerView.addSubview(materialView)
        containerView.addSubview(glassView)
        NSLayoutConstraint.activate([
            materialView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            materialView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            materialView.topAnchor.constraint(equalTo: containerView.topAnchor),
            materialView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),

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
        applyTuning()
        installLocalMonitors()
    }

    func applyTuning(_ tuning: GlassTuningConfig = .shared) {
        let radius = CGFloat(tuning.cornerRadius)
        glassView.cornerRadius = radius
        materialView.layer?.cornerRadius = radius
        materialView.material = tuning.materialKind.nsMaterial

        if isReduceTransparency {
            materialView.isHidden = true
            glassView.isHidden = true
            containerView.layer?.cornerRadius = radius
            return
        }

        switch tuning.backdropMode {
        case .clearOverMaterial:
            materialView.isHidden = false
            materialView.alphaValue = CGFloat(tuning.materialAlpha)
            glassView.style = .clear
        case .regular:
            materialView.isHidden = true
            glassView.style = .regular
        case .clear:
            materialView.isHidden = true
            glassView.style = .clear
        }

        if tuning.tintAlpha > 0.001 {
            glassView.tintColor = NSColor(white: CGFloat(tuning.tintGray), alpha: CGFloat(tuning.tintAlpha))
        } else {
            // Subtle twilight-lavender whisper tint so cards harmonize with Vesper's palette without muddy gray.
            glassView.tintColor = NSColor(red: 0.44, green: 0.30, blue: 0.74, alpha: 0.07)
        }

        if #available(macOS 27.0, *) {
            glassView.effectIsInteractive = tuning.interactiveGlass
        }
        glassView.isHidden = false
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
            materialView.appearance = nil
        case .light:
            let app = NSAppearance(named: .aqua)
            appearance = app
            glassView.appearance = app
            materialView.appearance = app
        case .dark:
            let app = NSAppearance(named: .darkAqua)
            appearance = app
            glassView.appearance = app
            materialView.appearance = app
        }
    }

    func setReduceTransparency(_ reduced: Bool) {
        isReduceTransparency = reduced
        if reduced {
            materialView.isHidden = true
            glassView.isHidden = true
            containerView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            containerView.layer?.cornerRadius = CGFloat(GlassTuningConfig.shared.cornerRadius)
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
            if let hosting = containerView.subviews.first(where: { $0 !== glassView && $0 !== materialView }) {
                hosting.removeFromSuperview()
                glassView.contentView = hosting
                NSLayoutConstraint.activate([
                    hosting.leadingAnchor.constraint(equalTo: glassView.leadingAnchor),
                    hosting.trailingAnchor.constraint(equalTo: glassView.trailingAnchor),
                    hosting.topAnchor.constraint(equalTo: glassView.topAnchor),
                    hosting.bottomAnchor.constraint(equalTo: glassView.bottomAnchor)
                ])
            }
            containerView.layer?.backgroundColor = NSColor.clear.cgColor
            containerView.layer?.cornerRadius = 0
            applyTuning()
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
            case "i":
                if self.onCommandShortcut?(.attachFullScreen) == true { return nil }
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
