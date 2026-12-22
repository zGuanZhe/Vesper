import Foundation
import Testing
@testable import GlintCore

@Suite("GlintCore Tests")
struct GlintCoreTests {
    @Test("ReasoningStreamFilter separates inline think blocks split across chunks")
    func reasoningFilterSplitTags() {
        var filter = ReasoningStreamFilter()
        let c1 = filter.pushContent("<thi")
        #expect(c1.reasoning.isEmpty)
        #expect(c1.content.isEmpty)

        let c2 = filter.pushContent("nk>step 1 ")
        #expect(c2.reasoning == "step 1 ")
        #expect(c2.content.isEmpty)

        let c3 = filter.pushContent("step 2</th")
        #expect(c3.reasoning == "step 2")
        #expect(c3.content.isEmpty)

        let c4 = filter.pushContent("ink>Hello **world**")
        #expect(c4.reasoning.isEmpty)
        #expect(c4.content == "Hello **world**")

        let tail = filter.finish()
        #expect(tail.reasoning.isEmpty)
        #expect(tail.content.isEmpty)
    }

    @Test("ReasoningStreamFilter flushes dangling partial bracket at finish")
    func reasoningFilterDanglingTag() {
        var filter = ReasoningStreamFilter()
        let c1 = filter.pushContent("x < y")
        #expect(c1.content == "x < y")

        let c2 = filter.pushContent(" and <t")
        #expect(c2.content == " and ")

        let tail = filter.finish()
        #expect(tail.content == "<t")
    }

    @Test("PromptTemplates detects CJK vs English target direction")
    func promptLanguageDirection() {
        #expect(PromptTemplates.targetLanguage(for: "你好，这是一段测试文本", preferred: "简体中文") == "English")
        #expect(PromptTemplates.targetLanguage(for: "熵", preferred: "简体中文") == "English")
        #expect(PromptTemplates.targetLanguage(for: "Liquid Glass refracts light.", preferred: "简体中文") == "简体中文")
        #expect(PromptTemplates.targetLanguage(for: "Apple 的 Liquid Glass 设计语言", preferred: "简体中文") == "English")
        #expect(PromptTemplates.targetLanguage(for: "The term 熵 (entropy) measures disorder.", preferred: "简体中文") == "简体中文")
    }

    @Test("CardEscapePolicy peels innermost state before dismissing")
    func escapePolicyOrder() {
        #expect(CardEscapePolicy.resolve(isStreaming: true, composerText: "hi", hasSubSelection: true, hasAttachment: true) == .cancelStreaming)
        #expect(CardEscapePolicy.resolve(isStreaming: false, composerText: "hi", hasSubSelection: true, hasAttachment: true) == .clearComposer)
        #expect(CardEscapePolicy.resolve(isStreaming: false, composerText: "   ", hasSubSelection: true, hasAttachment: true) == .clearSubSelection)
        #expect(CardEscapePolicy.resolve(isStreaming: false, composerText: "", hasSubSelection: false, hasAttachment: true) == .clearAttachment)
        #expect(CardEscapePolicy.resolve(isStreaming: false, composerText: "", hasSubSelection: false, hasAttachment: false) == .dismiss)
    }

    @Test("ImageAttachment formats pixel resolution metadata")
    func imageAttachmentResolution() {
        let attachment = ImageAttachment(data: Data([0xFF, 0xD8]), pixelWidth: 1600, pixelHeight: 1038)
        #expect(attachment.mimeType == "image/jpeg")
        #expect(attachment.resolutionText == "1600×1038")
    }

    @Test("OpenAICompatibleProvider parses content, reasoning_content, and usage chunks")
    func sseChunkParsing() throws {
        let reasoningJSON = #"{"choices":[{"delta":{"reasoning_content":"think"}}]}"#
        let r = OpenAICompatibleProvider.parseSSEChunk(Data(reasoningJSON.utf8))
        #expect(r.reasoning == "think")
        #expect(r.content == nil)

        let contentJSON = #"{"choices":[{"delta":{"content":"answer"}}],"usage":{"prompt_tokens":10,"completion_tokens":5}}"#
        let c = OpenAICompatibleProvider.parseSSEChunk(Data(contentJSON.utf8))
        #expect(c.content == "answer")
        #expect(c.usage == TokenUsage(promptTokens: 10, completionTokens: 5))
    }

    @Test("OpenAICompatibleProvider encodes multimodal image blocks when present")
    func encodeImageParts() throws {
        let msg = ConversationMessage(
            role: .user,
            displayText: "这是什么",
            parts: [.text("这是什么"), .image(data: Data([1, 2, 3]), mimeType: "image/png")]
        )
        let req = ChatRequest(model: "glm-5.4", systemPrompt: "sys", messages: [msg])
        let data = try OpenAICompatibleProvider.encodeRequestBody(req)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let messages = json?["messages"] as? [[String: Any]]
        let userContent = messages?.last?["content"] as? [[String: Any]]
        #expect(userContent?.count == 2)
        #expect(userContent?.last?["type"] as? String == "image_url")
    }

    @Test("ActionRegistry prioritizes sub-selection over full context with natural prompt")
    func actionPrioritizesSubSelection() {
        let ctx = CapturedContext(origin: .screenOCR, text: "Full OCR paragraph with entropy term.")
        let sub = SubSelection(text: "entropy", surroundingText: ctx.text, origin: .context)
        let snapshot = CardContextSnapshot(context: ctx, subSelection: sub, latestAnswerText: nil, isStreaming: false)
        let registry = ActionRegistry()
        let actions = registry.availableActions(for: snapshot)
        #expect(actions.count == 3)

        let cmd = BuiltinActions.explain.makeCommand(for: snapshot, settings: AppSettings())
        if case .runPrompt(_, let tag, let prompt, let quote, _) = cmd {
            #expect(tag == "explain")
            #expect(quote == "entropy")
            #expect(prompt.contains("「entropy」"))
            #expect(prompt.contains("Full OCR paragraph"))
            #expect(!prompt.contains("<quote>"))
            #expect(!prompt.contains("<context>"))
            #expect(!prompt.contains("<surrounding>"))
        } else {
            Issue.record("Expected runPrompt command")
        }
    }

    @Test("PromptTemplates produce natural prompts without leaking XML tags")
    func promptsContainNoXMLScaffolding() {
        let t = PromptTemplates.translatePrompt(text: "Focus input", preferredLanguage: "简体中文")
        let e = PromptTemplates.explainPrompt(text: "聚焦输入框")
        let q = PromptTemplates.questionPrompt(question: "这是什么？", context: "示例原文", attachedQuote: "示例")
        for output in [t, e, q, PromptTemplates.defaultSystemPrompt] {
            #expect(!output.contains("<context>"))
            #expect(!output.contains("<quote>"))
            #expect(!output.contains("<surrounding>"))
        }
    }

    @Test("InMemorySessionStore deduplicates, orders latest-first, and enforces capacity")
    func sessionStoreCapacity() async {
        let store = InMemorySessionStore(capacity: 2)
        let s1 = ConversationSession(context: CapturedContext(origin: .selection, text: "one"))
        let s2 = ConversationSession(context: CapturedContext(origin: .selection, text: "two"))
        let s3 = ConversationSession(context: CapturedContext(origin: .selection, text: "three"))
        await store.save(s1)
        await store.save(s2)
        await store.save(s3)
        let recent = await store.recent(limit: 5)
        #expect(recent.count == 2)
        #expect(recent.first?.id == s3.id)
        #expect(recent.last?.id == s2.id)
    }

    @Test("AppSettings vision model override falls back to defaultModel")
    func visionModelFallback() {
        var settings = AppSettings(defaultModel: "deepseek-v4.1-flash", visionModelOverride: "")
        #expect(settings.effectiveModel(forVision: true) == "deepseek-v4.1-flash")
        settings.visionModelOverride = "glm-5.4"
        #expect(settings.effectiveModel(forVision: true) == "glm-5.4")
        #expect(settings.effectiveModel(forVision: false) == "deepseek-v4.1-flash")
    }

    @Test("BranchMetadata formats depth badges and counts inherited user turns")
    func branchMetadataStats() {
        let history = [
            ConversationMessage(role: .user, displayText: "q1"),
            ConversationMessage(role: .assistant, displayText: "a1"),
            ConversationMessage(role: .user, displayText: "q2"),
            ConversationMessage(role: .assistant, displayText: "a2")
        ]
        let b1 = BranchMetadata(parentSessionID: UUID(), depth: 1, anchorLabel: "  Liquid Glass ", inheritedMessages: history)
        #expect(b1.badgeTitle == "分支")
        #expect(b1.inheritedTurnCount == 2)
        #expect(b1.anchorLabel == "Liquid Glass")

        let b2 = BranchMetadata(parentSessionID: UUID(), depth: 2, inheritedMessages: history)
        #expect(b2.badgeTitle == "分支 2")
    }

    @Test("RibbonLayoutSolver shifts group leftward with zero overlap when parent sits near right edge")
    func ribbonShiftsLeftWithoutOverlap() {
        let p = RibbonItemSpec(id: UUID(), idealWidth: 392, minWidth: 296, height: 260)
        let b1 = RibbonItemSpec(id: UUID(), idealWidth: 356, minWidth: 296, height: 180)
        let slots = RibbonLayoutSolver.solve(
            items: [p, b1],
            anchorIndex: 0,
            anchorMinX: 1020,
            anchorTopY: 820,
            visibleMinX: 0,
            visibleMaxX: 1440,
            visibleMinY: 0,
            visibleMaxY: 900,
            margin: 16,
            gap: 12
        )
        #expect(slots.count == 2)
        #expect(slots[1].maxX <= 1424)
        #expect(slots[0].maxX + 12 <= slots[1].x + 0.01)
        #expect(slots[0].width == 392)
        #expect(slots[1].width == 356)
    }

    @Test("RibbonLayoutSolver smoothly squeezes widths proportionally for 4 simultaneous windows with zero overlap")
    func ribbonSqueezesFourWindowsWithoutOverlap() {
        let items = [
            RibbonItemSpec(id: UUID(), idealWidth: 392, minWidth: 296, height: 280),
            RibbonItemSpec(id: UUID(), idealWidth: 356, minWidth: 296, height: 220),
            RibbonItemSpec(id: UUID(), idealWidth: 356, minWidth: 296, height: 220),
            RibbonItemSpec(id: UUID(), idealWidth: 356, minWidth: 296, height: 220)
        ]
        let slots = RibbonLayoutSolver.solve(
            items: items,
            anchorIndex: 2,
            anchorMinX: 700,
            anchorTopY: 820,
            visibleMinX: 0,
            visibleMaxX: 1440,
            visibleMinY: 0,
            visibleMaxY: 900,
            margin: 16,
            gap: 12
        )
        #expect(slots.count == 4)
        #expect(slots[0].x >= 16)
        #expect(slots[3].maxX <= 1424)
        for i in 0..<3 {
            #expect(slots[i].maxX + 7.9 <= slots[i + 1].x)
            #expect(slots[i].width >= 296)
        }
    }

    @Test("ReasoningStreamFilter handles multiple case-insensitive think blocks")
    func reasoningMultipleBlocks() {
        var filter = ReasoningStreamFilter()
        let out = filter.pushContent("<THINK>a</THINK>hello <think>b</think>world")
        let tail = filter.finish()
        #expect(out.reasoning + tail.reasoning == "ab")
        #expect(out.content + tail.content == "hello world")
    }

    @Test("RibbonLayoutSolver clamps 5 branches cleanly within screen bounds")
    func ribbonFiveBranchesStayInBounds() {
        let items = (0..<5).map { _ in
            RibbonItemSpec(id: UUID(), idealWidth: 356, minWidth: 296, height: 220)
        }
        let slots = RibbonLayoutSolver.solve(
            items: items,
            anchorIndex: 2,
            anchorMinX: 600,
            anchorTopY: 820,
            visibleMinX: 0,
            visibleMaxX: 1440,
            visibleMinY: 0,
            visibleMaxY: 900
        )
        #expect(slots.count == 5)
        #expect(slots.first!.x >= 16)
        #expect(slots.last!.maxX <= 1424)
    }
}
