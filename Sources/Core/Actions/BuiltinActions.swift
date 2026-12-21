import Foundation

public enum BuiltinActions {
    public static let translate = TranslateCardAction()
    public static let explain = ExplainCardAction()
    public static let copy = CopyCardAction()

    public static let all: [any CardActionProtocol] = [
        translate,
        explain,
        copy
    ]
}

public struct TranslateCardAction: CardActionProtocol {
    public let id = "builtin.translate"
    public let title = "翻译"
    public let systemImage = "character.bubble"
    public let preferredModelOverride: String? = nil

    public init() {}

    public func isAvailable(for snapshot: CardContextSnapshot) -> Bool {
        snapshot.hasPrimaryText
    }

    public func makeCommand(for snapshot: CardContextSnapshot, settings: AppSettings) -> CardActionCommand? {
        guard let text = snapshot.primaryText else { return nil }
        let surrounding = snapshot.subSelection?.surroundingText
        let prompt = PromptTemplates.translatePrompt(
            text: text,
            preferredLanguage: settings.preferredTranslationLanguage,
            surrounding: surrounding
        )
        let quote = snapshot.subSelection?.text
        return .runPrompt(
            displayLabel: "翻译",
            actionTag: "translate",
            prompt: prompt,
            attachedQuote: quote,
            modelOverride: preferredModelOverride
        )
    }
}

public struct ExplainCardAction: CardActionProtocol {
    public let id = "builtin.explain"
    public let title = "解释"
    public let systemImage = "sparkles"
    public let preferredModelOverride: String? = nil

    public init() {}

    public func isAvailable(for snapshot: CardContextSnapshot) -> Bool {
        snapshot.hasPrimaryText
    }

    public func makeCommand(for snapshot: CardContextSnapshot, settings: AppSettings) -> CardActionCommand? {
        guard let text = snapshot.primaryText else { return nil }
        let surrounding = snapshot.subSelection?.surroundingText
        let prompt = PromptTemplates.explainPrompt(text: text, surrounding: surrounding)
        let quote = snapshot.subSelection?.text
        return .runPrompt(
            displayLabel: "解释",
            actionTag: "explain",
            prompt: prompt,
            attachedQuote: quote,
            modelOverride: preferredModelOverride
        )
    }
}

public struct CopyCardAction: CardActionProtocol {
    public let id = "builtin.copy"
    public let title = "复制"
    public let systemImage = "doc.on.doc"
    public let preferredModelOverride: String? = nil

    public init() {}

    public func isAvailable(for snapshot: CardContextSnapshot) -> Bool {
        snapshot.hasPrimaryText
    }

    public func makeCommand(for snapshot: CardContextSnapshot, settings: AppSettings) -> CardActionCommand? {
        guard let text = snapshot.primaryText else { return nil }
        return .copy(text)
    }
}
