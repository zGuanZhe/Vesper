import AppKit
import SwiftUI
import VesperCore

// MARK: - Full-Screen Transparent Overlay Panel

final class ScreenCanvasOverlayPanel: NSPanel {
    static let canvasLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)

    init(screenFrame: NSRect, canvasView: ScreenCanvasView) {
        super.init(
            contentRect: screenFrame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = Self.canvasLevel
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .none
        contentView = canvasView
    }

    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { false }
}

// MARK: - Floating Liquid Glass Toolbar Panel

final class ScreenCanvasToolbarPanel: NSPanel {
    static let toolbarLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)

    private let hostingView: NSView

    init<Content: View>(rootView: Content) {
        let hv = NSHostingView(rootView: rootView)
        hv.sizingOptions = [.intrinsicContentSize]
        self.hostingView = hv

        let initialRect = NSRect(x: 0, y: 0, width: 420, height: 76)
        super.init(
            contentRect: initialRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = Self.toolbarLevel
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .none

        contentView = hv
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    @objc var _hasActiveAppearance: Bool { true }

    func setDimmedForActiveStroke(_ dimmed: Bool) {
        ignoresMouseEvents = dimmed
        let targetAlpha: CGFloat = dimmed ? 0.16 : 1.0
        guard abs(alphaValue - targetAlpha) > 0.01 else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = dimmed ? 0.12 : 0.20
            animator().alphaValue = targetAlpha
        }
    }

    func updateAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system: appearance = nil
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        }
    }
}

// MARK: - Minimal Liquid Glass Floating Capsule HUD

struct ScreenCanvasToolbarView: View {
    @Bindable var viewModel: ScreenCanvasViewModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 6) {
            if let toast = viewModel.toastMessage {
                toastPill(toast)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else if viewModel.isSnippingPin {
                hintPill(
                    icon: "crop",
                    text: "框选贴图区域（轻点两下拖 / 按住拖，含背景与笔迹）· Esc 取消"
                )
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else if viewModel.showHintBanner {
                hintPill(
                    icon: "hand.tap",
                    text: "轻点两下拖画 · 空格连续写 · T 打字标注 · 再点工具取消选中可切窗口"
                )
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            HStack(spacing: 6) {
                // Selectable Pen, Text & Eraser (click active tool again to deselect & switch windows freely)
                HStack(spacing: 3.5) {
                    iconButton(
                        systemImage: "pencil.tip",
                        help: (!viewModel.isPassThrough && !viewModel.isSnippingPin && viewModel.activeTool == .pen)
                            ? "画笔已选中（再次点击取消选中，自由切换窗口 · Tab）"
                            : "画笔 (1)",
                        isActive: viewModel.activeTool == .pen && !viewModel.isSnippingPin && !viewModel.isPassThrough
                    ) {
                        viewModel.onSelectTool?(.pen)
                    }

                    iconButton(
                        systemImage: "textformat",
                        help: (!viewModel.isPassThrough && !viewModel.isSnippingPin && viewModel.activeTool == .text)
                            ? "文字工具已选中（点击屏幕输入、拖动移位、再点取消选中 · T）"
                            : "文字标注：点击屏幕原地打字 (T / 3)",
                        isActive: viewModel.activeTool == .text && !viewModel.isSnippingPin && !viewModel.isPassThrough
                    ) {
                        viewModel.onSelectTool?(.text)
                    }

                    iconButton(
                        systemImage: "eraser",
                        help: (!viewModel.isPassThrough && !viewModel.isSnippingPin && viewModel.activeTool == .eraser)
                            ? "橡皮已选中（再次点击取消选中，自由切换窗口）"
                            : "整笔橡皮：划过擦除笔画或文字 (E / 2)",
                        isActive: viewModel.activeTool == .eraser && !viewModel.isSnippingPin && !viewModel.isPassThrough
                    ) {
                        viewModel.onSelectTool?(.eraser)
                    }
                }

                dividerLine

                // 5 signature color dots for the silky pen
                HStack(spacing: 5.5) {
                    ForEach(CanvasColorPreset.allCases) { preset in
                        colorDot(preset)
                    }
                }
                .padding(.horizontal, 2)

                dividerLine

                // Minimal actions: Undo, Clear, Snip-to-Pin, Restore Last Pin, Save Snapshot
                HStack(spacing: 4) {
                    iconButton(
                        systemImage: "arrow.uturn.backward",
                        help: "撤销 (⌘Z)",
                        isActive: false,
                        disabled: !viewModel.canUndo
                    ) {
                        viewModel.onUndo?()
                    }

                    iconButton(
                        systemImage: "trash",
                        help: "清空笔迹 (K / ⌫)",
                        isActive: false,
                        disabled: !viewModel.hasInk
                    ) {
                        viewModel.onClear?()
                    }

                    iconButton(
                        systemImage: "pin",
                        help: viewModel.isSnippingPin
                            ? "取消框选贴图 (Esc)"
                            : "框选切贴图：悬浮置顶、不随滚动 (P)",
                        isActive: viewModel.isSnippingPin
                    ) {
                        viewModel.onToggleSnipMode?()
                    }

                    iconButton(
                        systemImage: "clock.arrow.circlepath",
                        help: "恢复上次关闭的桌面贴图 (⇧P)",
                        isActive: false,
                        disabled: !viewModel.canRestoreLastPin
                    ) {
                        viewModel.onRestoreLastPin?()
                    }

                    iconButton(
                        systemImage: viewModel.isSavingSnapshot ? "hourglass" : "square.and.arrow.down",
                        help: "保存当前涂鸦桌面截图到桌面并复制 (⌘S)",
                        isActive: false,
                        disabled: viewModel.isSavingSnapshot
                    ) {
                        viewModel.onSaveSnapshot?()
                    }
                }

                dividerLine

                // Ask Hiyori (↩)
                askHiyoriButton

                // Close (Esc / ⌥W)
                iconButton(
                    systemImage: "xmark",
                    help: "退出屏上画板 (Esc / ⌥W)",
                    isActive: false
                ) {
                    viewModel.onClose?()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .glassEffect(
                .clear.tint(
                    colorScheme == .dark
                        ? Color(red: 0.11, green: 0.08, blue: 0.21).opacity(0.42)
                        : Color(red: 0.96, green: 0.93, blue: 1.0).opacity(0.46)
                ),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.34 : 0.72),
                                GlassTokens.softLilac.opacity(0.32),
                                Color.white.opacity(colorScheme == .dark ? 0.14 : 0.40)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
            }
        }
        .padding(8)
        .fixedSize()
        .animation(.easeOut(duration: 0.18), value: viewModel.showHintBanner)
        .animation(.easeOut(duration: 0.16), value: viewModel.isSnippingPin)
        .animation(.easeOut(duration: 0.16), value: viewModel.toastMessage)
        .animation(.easeOut(duration: 0.16), value: viewModel.isPassThrough)
        .animation(.easeOut(duration: 0.16), value: viewModel.hasInk)
    }

    private func hintPill(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(GlassTokens.softLilac)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary.opacity(0.88))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .glassEffect(
            .clear.tint(
                colorScheme == .dark
                    ? Color(red: 0.11, green: 0.08, blue: 0.21).opacity(0.46)
                    : Color(red: 0.96, green: 0.93, blue: 1.0).opacity(0.58)
            ),
            in: Capsule()
        )
        .overlay {
            Capsule().strokeBorder(GlassTokens.softLilac.opacity(0.30), lineWidth: 0.6)
        }
    }

    private func toastPill(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GlassTokens.softLilac)
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary.opacity(0.92))
            if viewModel.toastFileURL != nil {
                Button("在访达中显示") {
                    viewModel.onRevealToastFile?()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(GlassTokens.softLilac)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(GlassTokens.primaryPurple.opacity(0.22), in: Capsule())
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .glassEffect(
            .clear.tint(
                colorScheme == .dark
                    ? Color(red: 0.12, green: 0.09, blue: 0.24).opacity(0.56)
                    : Color(red: 0.96, green: 0.93, blue: 1.0).opacity(0.68)
            ),
            in: Capsule()
        )
        .overlay {
            Capsule().strokeBorder(GlassTokens.softLilac.opacity(0.42), lineWidth: 0.7)
        }
    }

    private func colorDot(_ preset: CanvasColorPreset) -> some View {
        let rgb = preset.rgba(isDarkAppearance: colorScheme == .dark)
        let isSelected = viewModel.activeColor == preset
            && (viewModel.activeTool == .pen || viewModel.activeTool == .text)
            && !viewModel.isSnippingPin
            && !viewModel.isPassThrough
        return Button {
            viewModel.onSelectColor?(preset)
        } label: {
            Circle()
                .fill(Color(red: rgb.r, green: rgb.g, blue: rgb.b))
                .frame(width: 14, height: 14)
                .overlay {
                    Circle()
                        .strokeBorder(
                            Color.white.opacity(isSelected ? 0.95 : 0.28),
                            lineWidth: isSelected ? 2.0 : 0.8
                        )
                }
                .scaleEffect(isSelected ? 1.18 : 1.0)
                .animation(.spring(duration: 0.18, bounce: 0.2), value: isSelected)
        }
        .buttonStyle(.plain)
        .help(preset.displayName)
    }

    private func iconButton(
        systemImage: String,
        help: String,
        isActive: Bool,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(
                    disabled
                        ? Color.secondary.opacity(0.38)
                        : (isActive ? Color.white : .primary.opacity(0.86))
                )
                .frame(width: 26, height: 26)
                .background(
                    isActive
                        ? GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.80 : 0.88)
                        : Color.white.opacity(colorScheme == .dark ? 0.06 : 0.16),
                    in: Circle()
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }

    private var askHiyoriButton: some View {
        Button {
            viewModel.onAskHiyori?()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: viewModel.isCapturingForHiyori ? "hourglass" : "sparkles")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("问 Hiyori")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4.5)
            .background(
                LinearGradient(
                    colors: [
                        GlassTokens.primaryPurple.opacity(viewModel.hasInk ? 0.92 : 0.50),
                        GlassTokens.orchidGlow.opacity(viewModel.hasInk ? 0.82 : 0.42)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(Color.white.opacity(viewModel.hasInk ? 0.42 : 0.18), lineWidth: 0.6)
            }
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isCapturingForHiyori)
        .help("把圈画区域连同底图发给 Hiyori (↩)")
    }

    private var dividerLine: some View {
        Rectangle()
            .fill(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.30))
            .frame(width: 0.8, height: 15)
    }
}
