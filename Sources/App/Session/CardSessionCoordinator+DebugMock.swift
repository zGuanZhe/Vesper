#if DEBUG
import Foundation
import VesperCore

extension CardSessionCoordinator {
    func applyMockState(_ state: MockCardState) {
        cancelStreamInternal()
        isRecognizingOCR = false
        errorMessage = nil
        composerText = ""

        let sampleOCR = """
        底层玻璃：GlassCardPanel.swift 切为 NSGlassEffectView.style = .clear，并在 macOS 27+ 开启 effectIsInteractive = true；外框圆角 26pt，同心内槽 14pt。
        这段示例用于直接对比清透液态玻璃在不同壁纸与代码文字上方的柔和模糊度、对比度与边缘折射观感。
        """

        switch state {
        case .ready:
            resetSessionState()
        case .ocrText:
            context = CapturedContext(origin: .screenOCR, text: sampleOCR)
            isContextExpanded = true
            messages = []
            subSelection = nil
            phase = .contextAttached
        case .conversation:
            context = CapturedContext(origin: .screenOCR, text: sampleOCR)
            isContextExpanded = false
            subSelection = nil
            messages = [
                ConversationMessage(
                    role: .user,
                    displayText: "解释这段设计思路",
                    actionTag: "explain"
                ),
                ConversationMessage(
                    role: .assistant,
                    displayText: """
                    核心是在**通透感**和**可读性**之间找平衡：

                    - **底层柔化**：纯 `.clear` 几乎没有模糊，背景文字会直接穿透干扰阅读；垫一层薄 `NSVisualEffectView` 可按滑块精确控制模糊度。
                    - **避免双层描边**：外框保留系统原生镜面亮边，去掉手动重复叠加的粗白边框。
                    - **公式测试**：当折射偏移 $n_1 \\sin \\theta_1 = n_2 \\sin \\theta_2$ 时，边缘高光最接近物理玻璃。

                    ```swift
                    glassView.style = .clear
                    glassView.cornerRadius = 26
                    ```
                    """,
                    reasoning: "先对比用户截图里 Spotlight 的柔和模糊度，再解释为什么纯 .clear 叠加双边框会显得杂乱。",
                    usage: TokenUsage(promptTokens: 128, completionTokens: 96),
                    isStreaming: false
                )
            ]
            phase = .conversing
        case .subSelection:
            applyMockState(.conversation)
            subSelection = SubSelection(
                text: "effectIsInteractive",
                surroundingText: sampleOCR,
                origin: .answer
            )
        }
    }
}
#endif
