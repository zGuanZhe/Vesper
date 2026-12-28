import AppKit
import OSLog
import QuartzCore
import SwiftUI
import VesperCore

/// Non-interactive overlay pinned 1:1 to `NSGlassEffectView`'s exact outer bounds and continuous
/// squircle corner radius, providing a crisp Apple-style outer border brighten when focused.
final class OuterFocusRimView: NSView {
    private let gradientLayer = CAGradientLayer()
    private let borderMaskLayer = CALayer()
    private var currentCornerRadius: CGFloat = 24

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        gradientLayer.startPoint = CGPoint(x: 0.0, y: 1.0)
        gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.0)
        borderMaskLayer.backgroundColor = NSColor.clear.cgColor
        borderMaskLayer.borderColor = NSColor.white.cgColor
        borderMaskLayer.borderWidth = 1.0
        borderMaskLayer.cornerCurve = .continuous
        gradientLayer.mask = borderMaskLayer
        layer?.addSublayer(gradientLayer)
        updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func updateGeometry(cornerRadius: CGFloat) {
        currentCornerRadius = cornerRadius
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        borderMaskLayer.frame = bounds
        let r = min(cornerRadius, min(bounds.width, bounds.height) * 0.5)
        borderMaskLayer.cornerRadius = max(0, r)
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        updateGeometry(cornerRadius: currentCornerRadius)
    }

    func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if dark {
            gradientLayer.colors = [
                NSColor(calibratedWhite: 1.0, alpha: 0.56).cgColor,
                NSColor(calibratedRed: 0.82, green: 0.72, blue: 1.0, alpha: 0.36).cgColor,
                NSColor(calibratedWhite: 1.0, alpha: 0.26).cgColor
            ]
        } else {
            gradientLayer.colors = [
                NSColor(calibratedWhite: 1.0, alpha: 0.94).cgColor,
                NSColor(calibratedRed: 0.62, green: 0.44, blue: 0.98, alpha: 0.34).cgColor,
                NSColor(calibratedWhite: 1.0, alpha: 0.60).cgColor
            ]
        }
        CATransaction.commit()
    }
}

/// Container root that synchronizes `glassView`, `materialView`, `clipView`, `hostingView`, and
/// `focusRimView` cleanly during both static resizes and VSync-driven liquid morph transitions.
final class GlassPanelContainerView: NSView {
    var onLayoutBounds: (() -> Void)?

    override func layout() {
        super.layout()
        onLayoutBounds?()
    }
}

final class GlassCardPanel: NSPanel {
    static let animLogger = Logger(subsystem: "com.guan.Vesper", category: "liquidAnim")

    let materialView = NSVisualEffectView()
    let glassView = NSGlassEffectView()
    let containerView = GlassPanelContainerView()
    let clipView = NSView()
    let hostingView: NSView
    let focusRimView = OuterFocusRimView()

    private nonisolated(unsafe) var localMouseUpMonitor: Any?
    private nonisolated(unsafe) var localMouseDownMonitor: Any?
    private nonisolated(unsafe) var localKeyDownMonitor: Any?
    private var lastMouseDownPoint: CGPoint?
    var isReduceTransparency = false
    var isFocusedAppearance = false

    // VSync-driven liquid flow morph state
    var liquidDisplayLink: CADisplayLink?
    var liquidFallbackTimer: Timer?
    var isLiquidAnimating = false
    var liquidStartTime: CFTimeInterval = 0
    var liquidDuration: CFTimeInterval = 0.46
    var liquidIsOpening: Bool = true
    var liquidOrigin: LiquidUnfoldOrigin = .aboveCompanion
    var liquidTickCount: Int = 0
    var liquidInitialRimAlpha: CGFloat = 0
    var liquidCompletion: (@MainActor () -> Void)?

    var isDismissingLiquid: Bool {
        isLiquidAnimating && !liquidIsOpening
    }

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
        let hv = NSHostingView(rootView: rootView)
        hv.sizingOptions = []
        self.hostingView = hv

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
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .none

        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = NSColor.clear.cgColor
        containerView.autoresizingMask = [.width, .height]

        materialView.blendingMode = .behindWindow
        materialView.state = .active
        materialView.wantsLayer = true
        materialView.layer?.cornerCurve = .continuous
        materialView.layer?.masksToBounds = true

        clipView.wantsLayer = true
        clipView.layer?.backgroundColor = NSColor.clear.cgColor
        clipView.layer?.cornerCurve = .continuous
        clipView.layer?.masksToBounds = true
        clipView.addSubview(hostingView)

        glassView.wantsLayer = true
        glassView.layer?.borderWidth = 0
        glassView.layer?.borderColor = nil
        glassView.contentView = clipView

        focusRimView.alphaValue = 0

        containerView.addSubview(materialView)
        containerView.addSubview(glassView)
        containerView.addSubview(focusRimView)

        containerView.onLayoutBounds = { [weak self] in
            self?.syncFullBoundsIfIdle()
        }

        contentView = containerView
        applyTuning()
        syncFullBoundsIfIdle()
        installLocalMonitors()
    }

    func applyTuning(_ tuning: GlassTuningConfig = .shared) {
        let radius = CGFloat(tuning.cornerRadius)
        if !isLiquidAnimating {
            glassView.cornerRadius = radius
            materialView.layer?.cornerRadius = radius
            clipView.layer?.cornerRadius = radius
            focusRimView.updateGeometry(cornerRadius: radius)
        }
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

        // Apply `NSGlassEffectView` internal `_variant` strictly AFTER setting `.style`
        // (setting `.style` resets `_variant` back to 1/2).
        Self.applyGlassVariant(tuning.glassVariant, to: glassView)

        if tuning.tintAlpha > 0.001 {
            glassView.tintColor = NSColor(white: CGFloat(tuning.tintGray), alpha: CGFloat(tuning.tintAlpha))
        } else if tuning.glassVariant >= 0 {
            // Pure Apple-native variant optics when explicitly testing an internal variant.
            glassView.tintColor = nil
        } else if tuning.backdropMode == .clear {
            // Smoked-amethyst crystal tint for native `.clear` Liquid Glass:
            // eliminates `.regular`'s milky haze while absorbing enough glare to keep text sharp.
            glassView.tintColor = NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                if isDark {
                    return NSColor(red: 0.10, green: 0.07, blue: 0.19, alpha: 0.28)
                }
                return NSColor(red: 0.96, green: 0.93, blue: 1.0, alpha: 0.24)
            }
        } else {
            // Airy, barely-there lavender whisper tint for `.regular` / `.clearOverMaterial`.
            glassView.tintColor = NSColor(red: 0.48, green: 0.34, blue: 0.78, alpha: 0.035)
        }

        if #available(macOS 27.0, *) {
            glassView.effectIsInteractive = tuning.interactiveGlass
        }
        glassView.isHidden = false
    }

    static func applyGlassVariant(_ variant: Int, to glassView: NSGlassEffectView) {
        guard variant >= 0 else { return }
        let setter = NSSelectorFromString("set_variant:")
        guard glassView.responds(to: setter) else { return }
        glassView.setValue(variant, forKey: "_variant")
    }

    deinit {
        if let localMouseUpMonitor { NSEvent.removeMonitor(localMouseUpMonitor) }
        if let localMouseDownMonitor { NSEvent.removeMonitor(localMouseDownMonitor) }
        if let localKeyDownMonitor { NSEvent.removeMonitor(localKeyDownMonitor) }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Keeps `NSGlassEffectView` in its live optical Liquid Glass state even while the floating panel
    /// is unfocused (prevents AppKit from abruptly collapsing `.clear` refraction into an opaque
    /// blurred slab), while leaving genuine `_hasKeyAppearance` & text cursor focus untouched.
    @objc var _hasActiveAppearance: Bool { true }

    /// Smoothly illuminates or calms the panel's exact outer specular glass edge to indicate key focus.
    func setFocusedAppearance(_ focused: Bool, animated: Bool = true) {
        isFocusedAppearance = focused
        guard !isLiquidAnimating else { return }
        let targetAlpha: CGFloat = focused ? 1.0 : 0.0
        guard abs(focusRimView.alphaValue - targetAlpha) > 0.005 else { return }
        if !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            focusRimView.layer?.removeAllAnimations()
            focusRimView.alphaValue = targetAlpha
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = focused ? 0.20 : 0.24
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            focusRimView.animator().alphaValue = targetAlpha
        }
    }

    func updateAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system:
            appearance = nil
            glassView.appearance = nil
            materialView.appearance = nil
            focusRimView.appearance = nil
        case .light:
            let app = NSAppearance(named: .aqua)
            appearance = app
            glassView.appearance = app
            materialView.appearance = app
            focusRimView.appearance = app
        case .dark:
            let app = NSAppearance(named: .darkAqua)
            appearance = app
            glassView.appearance = app
            materialView.appearance = app
            focusRimView.appearance = app
        }
        focusRimView.updateColors()
    }

    func setReduceTransparency(_ reduced: Bool) {
        guard isReduceTransparency != reduced else { return }
        isReduceTransparency = reduced
        if reduced {
            cancelLiquidAnimation()
            materialView.isHidden = true
            glassView.isHidden = true
            focusRimView.isHidden = true
            containerView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            containerView.layer?.cornerRadius = CGFloat(GlassTuningConfig.shared.cornerRadius)
            containerView.layer?.masksToBounds = true
            if hostingView.superview !== containerView {
                hostingView.removeFromSuperview()
                containerView.addSubview(hostingView)
            }
            hostingView.frame = containerView.bounds
        } else {
            focusRimView.isHidden = false
            if hostingView.superview !== clipView {
                hostingView.removeFromSuperview()
                clipView.addSubview(hostingView)
            }
            containerView.layer?.backgroundColor = NSColor.clear.cgColor
            containerView.layer?.cornerRadius = 0
            applyTuning()
            syncFullBoundsIfIdle()
        }
    }

    private func installLocalMonitors() {
        localMouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self, event.window === self else { return event }
            self.lastMouseDownPoint = event.locationInWindow
            if !self.isKeyWindow {
                self.makeKeyAndOrderFront(nil)
            }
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
