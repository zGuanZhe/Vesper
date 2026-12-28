import AppKit
import SwiftUI
import VesperCore

struct UnifiedCardView: View {
    @Bindable var coordinator: CardSessionCoordinator
    let onPreferredHeightChange: (CGFloat) -> Void
    let onLayoutModeChange: () -> Void
    let onOpenSettings: () -> Void
    let onClose: () -> Void

    @Namespace private var glassNS
    @State private var composerHeight: CGFloat = IMEComposerTextView.minHeight
    @State private var dismissedAccessibilityHint = false
    @State private var liquidCurtain: CGFloat = 1.35
    @Environment(\.colorScheme) private var colorScheme
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeaderBarView(
                coordinator: coordinator,
                glassNS: glassNS,
                onOpenSettings: onOpenSettings,
                onClose: onClose
            )

            VStack(alignment: .leading, spacing: 8) {
                if coordinator.hasLivePreviewCard {
                    ComputerUseViewportCardView(coordinator: coordinator)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }

                if let branch = coordinator.branchMetadata, branch.inheritedTurnCount > 0 {
                    InheritedHistoryPillView(
                        branch: branch,
                        isExpanded: $coordinator.isInheritedHistoryExpanded
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if coordinator.isRecognizingOCR {
                    OCRLoadingBannerView()
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else if let context = coordinator.context,
                          (coordinator.branchMetadata?.inheritedTurnCount ?? 0) == 0 {
                    ContextWellView(
                        context: context,
                        isExpanded: coordinator.isContextExpanded,
                        isCopied: coordinator.copiedFeedbackID == "context.copy",
                        onToggleExpand: {
                            withAnimation(GlassTokens.morphSpring) {
                                coordinator.isContextExpanded.toggle()
                            }
                        },
                        onCopy: {
                            coordinator.copyToPasteboard(context.trimmedText, feedbackKey: "context.copy")
                        },
                        onClear: {
                            withAnimation(GlassTokens.morphSpring) {
                                coordinator.clearContext()
                            }
                        }
                    )
                }

                if coordinator.messages.isEmpty && !coordinator.isRecognizingOCR {
                    if coordinator.context != nil {
                        CardActionPillBarView(coordinator: coordinator)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    } else if coordinator.pendingImage == nil && !coordinator.isAutoScreenCaptureEnabled {
                        AccessibilityHintBarView(dismissed: $dismissedAccessibilityHint)
                            .transition(.opacity)
                    }
                }

                if !coordinator.messages.isEmpty {
                    ConversationFeedView(
                        messages: coordinator.messages,
                        assistantDisplayName: coordinator.assistantDisplayName,
                        copiedFeedbackID: coordinator.copiedFeedbackID,
                        maxHeight: effectiveConversationMaxHeight,
                        onCopyMessage: { msg in
                            coordinator.copyToPasteboard(msg.displayText, feedbackKey: msg.id.uuidString)
                        },
                        onRetry: {
                            coordinator.retryLastTurn()
                        }
                    )
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                if let error = coordinator.errorMessage, coordinator.messages.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(GlassTokens.orchidGlow)
                        Text(error)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        GlassTokens.stopPlum.opacity(colorScheme == .dark ? 0.18 : 0.11),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }

                if let pendingImage = coordinator.pendingImage {
                    ImageAttachmentBarView(
                        attachment: pendingImage,
                        activeVisionModel: coordinator.activeVisionModelDisplay,
                        isExtractingOCR: coordinator.isExtractingAttachmentOCR,
                        onExtractOCR: {
                            withAnimation(GlassTokens.morphSpring) {
                                coordinator.extractOCRFromPendingImage()
                            }
                        },
                        onClear: {
                            withAnimation(GlassTokens.chipSpring) {
                                coordinator.clearPendingImage()
                            }
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .bottom)))
                } else if coordinator.isAutoScreenCaptureEnabled {
                    AutoScreenStatusBarView(
                        visionModelDisplay: coordinator.activeVisionModelDisplay,
                        onDisable: {
                            withAnimation(GlassTokens.chipSpring) {
                                coordinator.toggleAutoScreenCapture()
                            }
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .bottom)))
                }

                if let subSelection = coordinator.subSelection {
                    let branchByDefault = coordinator.shouldBranchSubSelectionByDefault
                    SubSelectionBarView(
                        subSelection: subSelection,
                        defaultToBranch: branchByDefault,
                        namespace: glassNS,
                        onTranslate: {
                            withAnimation(GlassTokens.morphSpring) {
                                if branchByDefault {
                                    coordinator.branchTranslateSubSelection()
                                } else {
                                    coordinator.triggerAction(BuiltinActions.translate)
                                }
                            }
                        },
                        onExplain: {
                            withAnimation(GlassTokens.morphSpring) {
                                if branchByDefault {
                                    coordinator.branchExplainSubSelection()
                                } else {
                                    coordinator.triggerAction(BuiltinActions.explain)
                                }
                            }
                        },
                        onAlternateAction: {
                            withAnimation(GlassTokens.morphSpring) {
                                if branchByDefault {
                                    coordinator.triggerAction(BuiltinActions.explain)
                                } else {
                                    coordinator.branchExplainSubSelection()
                                }
                            }
                        },
                        onClear: {
                            withAnimation(GlassTokens.chipSpring) {
                                coordinator.clearSubSelection()
                            }
                        }
                    )
                }

                if coordinator.isAwaitingManualTakeover && !coordinator.isStreaming {
                    ManualTakeoverBarView {
                        withAnimation(GlassTokens.morphSpring) {
                            coordinator.continueAfterManualTakeover()
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                CardComposerBarView(
                    coordinator: coordinator,
                    composerHeight: $composerHeight,
                    glassNS: glassNS
                )
                .opacity(coordinator.isContentRevealed ? 1.0 : 0.0)
                .offset(x: coordinator.isContentRevealed ? 0 : -12)
                .blur(radius: coordinator.isContentRevealed ? 0 : 4.0)
                .animation(
                    coordinator.isContentRevealed
                        ? .timingCurve(0.22, 0.0, 0.16, 1.0, duration: 0.34).delay(0.02)
                        : .easeIn(duration: 0.14),
                    value: coordinator.isContentRevealed
                )
            }
            .padding(.horizontal, GlassTokens.cardPadding)
            .padding(.bottom, GlassTokens.cardPadding)
            .animation(GlassTokens.morphSpring, value: coordinator.phase)
            .animation(GlassTokens.morphSpring, value: coordinator.hasLivePreviewCard)
            .animation(GlassTokens.morphSpring, value: coordinator.showLivePreviewExpanded)
            .animation(GlassTokens.chipSpring, value: coordinator.isAwaitingManualTakeover)
            .animation(GlassTokens.morphSpring, value: coordinator.context?.id)
            .animation(GlassTokens.chipSpring, value: coordinator.subSelection?.id)
            .animation(GlassTokens.chipSpring, value: coordinator.pendingImage?.id)
            .animation(GlassTokens.chipSpring, value: coordinator.isAutoScreenCaptureEnabled)
            .animation(GlassTokens.morphSpring, value: coordinator.isContextExpanded)
        }
        .fixedSize(horizontal: false, vertical: true)
        .modifier(LiquidCurtainMaskModifier(progress: liquidCurtain))
        .onAppear {
            liquidCurtain = coordinator.isContentRevealed ? 1.35 : 0.0
        }
        .onChange(of: coordinator.isContentRevealed) { _, revealed in
            if revealed {
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    liquidCurtain = 1.35
                } else {
                    liquidCurtain = 0.0
                    withAnimation(.timingCurve(0.22, 0.0, 0.16, 1.0, duration: 0.35)) {
                        liquidCurtain = 1.35
                    }
                }
            } else {
                withAnimation(.timingCurve(0.36, 0.0, 0.24, 1.0, duration: 0.15)) {
                    liquidCurtain = 0.0
                }
            }
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .preference(key: CardPreferredHeightKey.self, value: geo.size.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            let hasExpandedReadingSurface = !coordinator.messages.isEmpty
                || (coordinator.context != nil && coordinator.isContextExpanded)
            let effectiveScrim = min(
                0.38,
                max(0.0, tuning.scrimAlpha + (hasExpandedReadingSurface ? 0.12 : 0.0))
            )
            Rectangle()
                .fill(
                    colorScheme == .dark
                        ? Color(red: 0.09, green: 0.06, blue: 0.17).opacity(effectiveScrim)
                        : Color(red: 0.97, green: 0.94, blue: 1.0).opacity(effectiveScrim)
                )
                .animation(.easeOut(duration: 0.22), value: hasExpandedReadingSurface)
        }
        .overlay {
            if tuning.showCustomRim {
                LiquidGlassRim(shape: RoundedRectangle(cornerRadius: CGFloat(tuning.cornerRadius), style: .continuous))
            }
        }
        .onPreferenceChange(CardPreferredHeightKey.self) { height in
            onPreferredHeightChange(height)
        }
        .onChange(of: coordinator.phase) { _, _ in
            onLayoutModeChange()
        }
        .onChange(of: coordinator.composerText) { oldVal, newVal in
            if oldVal.isEmpty && !newVal.isEmpty && !coordinator.speechInput.isListening {
                coordinator.emitCompanion(.bargeIn)
            }
        }
    }

    private var effectiveConversationMaxHeight: CGFloat {
        // Guarantee header + live PiP viewport + conversation + takeover bar + composer always stay
        // strictly within `GlassTokens.maxPanelHeight` (500pt) so the pinned PiP preview is never pushed off-screen.
        var budget = GlassTokens.maxConversationHeight
        if coordinator.hasLivePreviewCard {
            let showingExpandedFrame = coordinator.showLivePreviewExpanded && coordinator.livePreview.latestFrame != nil
            budget = showingExpandedFrame ? 152 : 298
        }
        if coordinator.isAwaitingManualTakeover && !coordinator.isStreaming {
            budget -= 44
        }
        let extraComposer = max(0, composerHeight - IMEComposerTextView.minHeight)
        return max(88, budget - extraComposer)
    }
}

/// Frame-interpolated `Animatable` horizontal soft-edge reveal mask synchronized with `GlassCardPanel`'s liquid wave.
private struct LiquidCurtainMaskModifier: ViewModifier, @MainActor Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.mask {
            if progress >= 1.34 {
                Color.black
            } else if progress <= 0.001 {
                Color.clear
            } else {
                let feather: CGFloat = 0.34
                let lead = min(1.0, max(0.0, progress - feather))
                let trail = min(1.0, max(lead + 0.001, progress))
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: lead),
                        .init(color: .clear, location: trail)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        }
    }
}
