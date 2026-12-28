import AppKit
import OSLog
import QuartzCore
import SwiftUI
import VesperCore

/// Non-interactive overlay pinned 1:1 to `NSGlassEffectView`'s exact outer bounds and continuous
/// squircle corner radius, providing a crisp Apple-style outer border brighten when focused.
private final class OuterFocusRimView: NSView {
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
private final class GlassPanelContainerView: NSView {
    var onLayoutBounds: (() -> Void)?

    override func layout() {
        super.layout()
        onLayoutBounds?()
    }
}

enum LiquidUnfoldOrigin: Sendable {
    /// Pours upward and rightward from a compact droplet right above Hiyori's head.
    case aboveCompanion
    /// Pours smoothly rightward from the parent card's trailing edge.
    case fromLeftEdge
    /// Blooms organically outward from the center (floating near cursor).
    case fromCenter
}

final class GlassCardPanel: NSPanel {
    private static let animLogger = Logger(subsystem: "com.guan.Vesper", category: "liquidAnim")

    let materialView = NSVisualEffectView()
    let glassView = NSGlassEffectView()
    private let containerView = GlassPanelContainerView()
    private let clipView = NSView()
    private let hostingView: NSView
    private let focusRimView = OuterFocusRimView()

    private nonisolated(unsafe) var localMouseUpMonitor: Any?
    private nonisolated(unsafe) var localMouseDownMonitor: Any?
    private nonisolated(unsafe) var localKeyDownMonitor: Any?
    private var lastMouseDownPoint: CGPoint?
    private var isReduceTransparency = false
    private var isFocusedAppearance = false

    // VSync-driven liquid flow morph state
    private var liquidDisplayLink: CADisplayLink?
    private var liquidFallbackTimer: Timer?
    private var isLiquidAnimating = false
    private var liquidStartTime: CFTimeInterval = 0
    private var liquidDuration: CFTimeInterval = 0.46
    private var liquidIsOpening: Bool = true
    private var liquidOrigin: LiquidUnfoldOrigin = .aboveCompanion
    private var liquidTickCount: Int = 0
    private var liquidInitialRimAlpha: CGFloat = 0
    private var liquidCompletion: (@MainActor () -> Void)?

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

    // MARK: - Liquid Flowing Unfold & Pull-Back Morph

    /// Pre-positions `glassView` at the initial seed droplet while the panel is still hidden so
    /// ordering the panel on screen never triggers a 1-frame full-size flash or idle bounds snap.
    func prepareForLiquidUnfold(origin: LiquidUnfoldOrigin) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !isReduceTransparency else {
            return
        }
        cancelLiquidAnimation()
        isLiquidAnimating = true
        liquidIsOpening = true
        liquidOrigin = origin
        focusRimView.layer?.removeAllAnimations()
        applyLiquidMorph(progress: 0.0)
    }

    /// Restores full internal glass bounds & alpha after `orderOut(nil)` so any non-liquid reopen
    /// path (e.g. post-screenshot restore) never inherits a collapsed dismiss frame.
    func resetLiquidSurfaceForReuse() {
        cancelLiquidAnimation()
        syncFullBoundsIfIdle()
    }

    /// Animates `NSGlassEffectView` itself frame-by-frame at VSync cadence:
    /// opens upward first (↑) from above Hiyori, then flows smoothly rightward (→) like water.
    func startLiquidUnfold(origin: LiquidUnfoldOrigin, completion: (@MainActor () -> Void)? = nil) {
        cancelLiquidAnimation()

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || isReduceTransparency {
            syncFullBoundsIfIdle()
            liquidCompletion = completion
            alphaValue = 0
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.10
                animator().alphaValue = 1
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    let done = self?.liquidCompletion
                    self?.liquidCompletion = nil
                    done?()
                }
            })
            return
        }

        isLiquidAnimating = true
        liquidIsOpening = true
        liquidOrigin = origin
        liquidDuration = 0.46
        liquidStartTime = CACurrentMediaTime()
        liquidTickCount = 0
        liquidCompletion = completion
        focusRimView.layer?.removeAllAnimations()

        // Apply initial liquid bead frame immediately and force NSGlassEffectView layout now
        // (clears any deferred closed-window layout left over from a prior orderOut).
        applyLiquidMorph(progress: 0.0)
        glassView.needsLayout = true
        glassView.layoutSubtreeIfNeeded()
        alphaValue = 1.0
        beginVSyncPump()
        Self.animLogger.info("unfold start bounds=(\(self.containerView.bounds.width), \(self.containerView.bounds.height))")
    }

    /// Reverses the liquid flow smoothly: contracts leftward first (←), then sinks downward (↓).
    func startLiquidDismiss(origin: LiquidUnfoldOrigin, completion: @escaping @MainActor () -> Void) {
        cancelLiquidAnimation()

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || isReduceTransparency {
            liquidCompletion = completion
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.08
                animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    self?.alphaValue = 1
                    let done = self?.liquidCompletion
                    self?.liquidCompletion = nil
                    done?()
                }
            })
            return
        }

        isLiquidAnimating = true
        liquidIsOpening = false
        liquidOrigin = origin
        liquidDuration = 0.32
        liquidStartTime = CACurrentMediaTime()
        liquidTickCount = 0
        liquidCompletion = completion
        isFocusedAppearance = false
        liquidInitialRimAlpha = focusRimView.alphaValue
        focusRimView.layer?.removeAllAnimations()

        applyLiquidMorph(progress: 0.0)
        beginVSyncPump()
        Self.animLogger.info("dismiss start")
    }

    func cancelLiquidAnimation() {
        liquidDisplayLink?.invalidate()
        liquidDisplayLink = nil
        liquidFallbackTimer?.invalidate()
        liquidFallbackTimer = nil
        liquidCompletion = nil
        isLiquidAnimating = false
    }

    private func beginVSyncPump() {
        let hostScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        if let hostScreen {
            let link = hostScreen.displayLink(target: self, selector: #selector(handleDisplayLinkTick(_:)))
            link.add(to: .main, forMode: .common)
            liquidDisplayLink = link
        } else {
            let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.stepLiquidAnimation()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            liquidFallbackTimer = timer
        }
    }

    @objc private func handleDisplayLinkTick(_ link: CADisplayLink) {
        stepLiquidAnimation()
    }

    private func stepLiquidAnimation() {
        guard isLiquidAnimating else {
            cancelLiquidAnimation()
            return
        }
        liquidTickCount += 1
        let elapsed = CACurrentMediaTime() - liquidStartTime
        let rawT = min(max(elapsed / max(liquidDuration, 0.01), 0.0), 1.0)
        applyLiquidMorph(progress: rawT)

        if rawT >= 1.0 {
            let done = liquidCompletion
            let wasOpening = liquidIsOpening
            let ticks = liquidTickCount
            cancelLiquidAnimation()
            if wasOpening {
                syncFullBoundsIfIdle()
                glassView.alphaValue = 1.0
                focusRimView.alphaValue = isFocusedAppearance ? 1.0 : 0.0
            }
            Self.animLogger.info("\(wasOpening ? "unfold" : "dismiss", privacy: .public) done ticks=\(ticks)")
            done?()
        }
    }

    private static func normalizedSegment(_ rawT: Double, start: Double, end: Double) -> Double {
        guard end > start else { return rawT >= end ? 1.0 : 0.0 }
        return min(max((rawT - start) / (end - start), 0.0), 1.0)
    }

    /// Exact unit cubic Bézier easing matching CoreAnimation timing curves, yielding C1-smooth
    /// zero-jerk transitions when bending between vertical and horizontal liquid phases.
    private static func cubicBezier(
        _ x: Double,
        x1: Double,
        y1: Double,
        x2: Double,
        y2: Double
    ) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }

        let cx = 3.0 * x1
        let bx = 3.0 * (x2 - x1) - cx
        let ax = 1.0 - cx - bx
        let cy = 3.0 * y1
        let by = 3.0 * (y2 - y1) - cy
        let ay = 1.0 - cy - by

        func sampleX(_ t: Double) -> Double { ((ax * t + bx) * t + cx) * t }
        func sampleY(_ t: Double) -> Double { ((ay * t + by) * t + cy) * t }
        func sampleDerivX(_ t: Double) -> Double { (3.0 * ax * t + 2.0 * bx) * t + cx }

        var t = x
        var low = 0.0
        var high = 1.0
        for _ in 0..<6 {
            let err = sampleX(t) - x
            if abs(err) < 1e-5 { break }
            if err < 0 { low = t } else { high = t }
            let d = sampleDerivX(t)
            if abs(d) > 1e-5 {
                let next = t - err / d
                if next > low && next < high {
                    t = next
                    continue
                }
            }
            t = 0.5 * (low + high)
        }
        return min(max(sampleY(t), 0.0), 1.0)
    }

    private func applyLiquidMorph(progress rawT: Double) {
        let full = containerView.bounds
        guard full.width > 1 && full.height > 1 else { return }
        let targetRadius = CGFloat(GlassTuningConfig.shared.cornerRadius)

        // Slender 7pt luminous glass filament for the vertical rise/sink so the upward stroke
        // reads as a delicate stream of liquid glass rather than a thick vertical pillar;
        // cornerRadius smoothly blooms from 3.5pt -> targetRadius as width unfolds rightward.
        let seedWidth: CGFloat = min(7.0, full.width * 0.08)
        let seedHeight: CGFloat = min(8.0, full.height * 0.10)

        let seedX: CGFloat
        let seedY: CGFloat
        switch liquidOrigin {
        case .aboveCompanion, .fromCenter:
            // Anchored on the bottom-left edge: rises straight UP (↑), then flows RIGHT (→);
            // reverses strictly LEFT (←), then sinks DOWN (↓) on close.
            seedX = 0
            seedY = 0
        case .fromLeftEdge:
            // Branch card opens vertically along the parent card's trailing seam, then flows right.
            seedX = 0
            seedY = (full.height - seedHeight) * 0.5
        }

        let wProgress: CGFloat
        let hProgress: CGFloat
        let glassAlpha: CGFloat

        if liquidIsOpening {
            // Stage 1 (↑ Upward rise): 0.00 -> 0.36, light slender liquid stroke rising up.
            let hU = Self.normalizedSegment(rawT, start: 0.00, end: 0.36)
            hProgress = CGFloat(Self.cubicBezier(hU, x1: 0.14, y1: 0.0, x2: 0.20, y2: 1.0))

            // Stage 2 (→ Rightward flow): overlaps crest at 0.22 -> 1.00 with zero-jerk entry and
            // long hydraulic deceleration tail so the bend from ↑ to → feels like flowing water.
            let wU = Self.normalizedSegment(rawT, start: 0.22, end: 1.00)
            wProgress = CGFloat(Self.cubicBezier(wU, x1: 0.24, y1: 0.0, x2: 0.14, y2: 1.0))

            glassAlpha = CGFloat(min(1.0, rawT / 0.08))
        } else {
            // Exact reverse Stage 1 (← Leftward draw): 0.00 -> 0.66 at full height back into
            // the slender 7pt vertical glass filament.
            let wU = Self.normalizedSegment(rawT, start: 0.00, end: 0.66)
            wProgress = CGFloat(1.0 - Self.cubicBezier(wU, x1: 0.34, y1: 0.0, x2: 0.20, y2: 1.0))

            // Exact reverse Stage 2 (↓ Downward sink): overlaps smoothly at 0.50 -> 1.00.
            let hU = Self.normalizedSegment(rawT, start: 0.50, end: 1.00)
            hProgress = CGFloat(1.0 - Self.cubicBezier(hU, x1: 0.30, y1: 0.0, x2: 0.68, y2: 1.0))

            // Stay crisp through the leftward pull and downward drop, dissolving at the very end.
            let fadeU = Self.normalizedSegment(rawT, start: 0.78, end: 1.00)
            let smoothFade = fadeU * fadeU * (3.0 - 2.0 * fadeU)
            glassAlpha = CGFloat(1.0 - smoothFade)
        }

        let curW = seedWidth + (full.width - seedWidth) * wProgress
        let curH = seedHeight + (full.height - seedHeight) * hProgress
        let curX = seedX * (1.0 - wProgress)
        let curY = seedY * (1.0 - hProgress)
        let curFrame = NSRect(x: curX, y: curY, width: curW, height: curH)
        let curRadius = min(curH * 0.5, min(curW * 0.5, targetRadius))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glassView.frame = curFrame
        glassView.cornerRadius = curRadius
        glassView.alphaValue = glassAlpha

        if !materialView.isHidden {
            materialView.frame = curFrame
            materialView.layer?.cornerRadius = curRadius
        }

        clipView.frame = NSRect(origin: .zero, size: curFrame.size)
        clipView.layer?.cornerRadius = curRadius

        // Keep hostingView pinned at full target size with subtle inertia along the rightward wave.
        let flowLeadDriftX: CGFloat = liquidIsOpening ? -8.0 * (1.0 - wProgress) : -5.0 * (1.0 - wProgress)
        hostingView.frame = NSRect(
            x: -curX + flowLeadDriftX,
            y: curH - full.height,
            width: full.width,
            height: full.height
        )

        focusRimView.frame = curFrame
        focusRimView.updateGeometry(cornerRadius: curRadius)
        if liquidIsOpening {
            focusRimView.alphaValue = isFocusedAppearance
                ? glassAlpha * (0.72 + 0.28 * wProgress)
                : 0.0
        } else {
            let rimFade = CGFloat(max(0.0, 1.0 - rawT / 0.30))
            focusRimView.alphaValue = liquidInitialRimAlpha * rimFade
        }
        CATransaction.commit()
    }

    private func syncFullBoundsIfIdle() {
        guard !isLiquidAnimating else { return }
        let full = containerView.bounds
        let radius = CGFloat(GlassTuningConfig.shared.cornerRadius)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        materialView.frame = full
        materialView.layer?.cornerRadius = radius
        glassView.frame = full
        glassView.cornerRadius = radius
        glassView.alphaValue = 1.0
        clipView.frame = NSRect(origin: .zero, size: full.size)
        clipView.layer?.cornerRadius = radius
        hostingView.frame = NSRect(origin: .zero, size: full.size)
        focusRimView.frame = full
        focusRimView.updateGeometry(cornerRadius: radius)
        CATransaction.commit()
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
