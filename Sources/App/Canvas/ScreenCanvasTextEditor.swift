import AppKit
import CoreGraphics
import VesperCore

/// Shared typography and measurement helpers so live `NSTextView` editing and committed
/// CoreGraphics rendering align pixel-for-pixel with zero visual shift on commit.
enum CanvasTextStyle {
    static let horizontalInset: CGFloat = 8
    static let verticalInset: CGFloat = 5
    static let minBoxWidth: CGFloat = 68
    static let maxBoxWidth: CGFloat = 560

    static func font(size: Double) -> NSFont {
        NSFont.systemFont(ofSize: CGFloat(size), weight: .semibold)
    }

    static func color(for preset: CanvasColorPreset, isDark: Bool) -> NSColor {
        let rgb = preset.rgba(isDarkAppearance: isDark)
        return NSColor(calibratedRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.98)
    }

    static func paragraphStyle() -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3.0
        style.lineBreakMode = .byWordWrapping
        return style
    }

    static func attributes(
        color preset: CanvasColorPreset,
        fontSize: Double,
        isDark: Bool,
        withReadabilityShadow: Bool
    ) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font(size: fontSize),
            .foregroundColor: color(for: preset, isDark: isDark),
            .paragraphStyle: paragraphStyle()
        ]
        if withReadabilityShadow {
            let shadow = NSShadow()
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.shadowBlurRadius = 4.5
            let isBrightInk = isDark || preset != .adaptiveInk
            shadow.shadowColor = (isBrightInk ? NSColor.black : NSColor.white)
                .withAlphaComponent(isDark ? 0.62 : 0.72)
            attrs[.shadow] = shadow
        }
        return attrs
    }

    static func measureBoxSize(text: String, fontSize: Double, maxWidth: CGFloat = maxBoxWidth) -> CGSize {
        let contentMaxW = max(minBoxWidth - horizontalInset * 2, maxWidth - horizontalInset * 2)
        let sample = text.isEmpty ? " " : text
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font(size: fontSize),
            .paragraphStyle: paragraphStyle()
        ]
        // Append trailing space when ending with newline so extra blank line height is measured.
        let measureStr = sample.hasSuffix("\n") ? (sample + " ") : sample
        let rect = (measureStr as NSString).boundingRect(
            with: NSSize(width: contentMaxW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let minLineH = ceil(font(size: fontSize).ascender - font(size: fontSize).descender + font(size: fontSize).leading)
        let contentW = ceil(rect.width) + 6
        let contentH = max(ceil(rect.height), minLineH)
        return CGSize(
            width: min(max(contentW + horizontalInset * 2, minBoxWidth), maxWidth),
            height: contentH + verticalInset * 2
        )
    }
}

/// IME-safe `NSTextView` subclass for in-place screen canvas text annotation.
/// - `Enter` (outside IME composition) commits
/// - `Shift+Enter` / `Option+Enter` inserts a newline
/// - `Esc` (outside IME composition) commits non-empty text or discards an empty box
/// - `⌘+` / `⌘-` resizes font live
@MainActor
final class CanvasInlineNSTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onAdjustFontSize: ((Double) -> Void)?
    var onMarkedTextStateChanged: (() -> Void)?

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onMarkedTextStateChanged?()
    }

    override func unmarkText() {
        super.unmarkText()
        onMarkedTextStateChanged?()
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command), !flags.contains(.option), !flags.contains(.control) {
            let key = event.charactersIgnoringModifiers ?? ""
            if key == "=" || key == "+" {
                onAdjustFontSize?(2.0)
                return
            }
            if key == "-" {
                onAdjustFontSize?(-2.0)
                return
            }
            if event.keyCode == 36 || event.keyCode == 76 {
                if !hasMarkedText() {
                    onCommit?()
                    return
                }
            }
        }
        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        if selector == #selector(insertNewline(_:)) {
            if hasMarkedText() {
                super.doCommand(by: selector)
                return
            }
            let flags = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
            if flags.contains(.shift) || flags.contains(.option) {
                super.insertNewline(nil)
                return
            }
            onCommit?()
            return
        }
        if selector == #selector(cancelOperation(_:)) {
            if hasMarkedText() {
                super.doCommand(by: selector)
                return
            }
            onCommit?()
            return
        }
        super.doCommand(by: selector)
    }
}

/// Translucent floating inline text editor container anchored at a fixed top-left point inside `ScreenCanvasView`.
@MainActor
final class CanvasInlineTextEditorView: NSView, NSTextViewDelegate {
    let editingItemID: UUID?
    private(set) var topLeftInCanvas: CGPoint
    private(set) var colorPreset: CanvasColorPreset
    private(set) var fontSize: Double

    let textView: CanvasInlineNSTextView
    private let placeholderLabel = NSTextField(labelWithString: "输入文字… (↵ 确认 · ⇧↵ 换行)")
    private var maxAllowedWidth: CGFloat

    var onCommit: ((_ itemID: UUID?, _ text: String, _ topLeft: CGPoint, _ color: CanvasColorPreset, _ fontSize: Double, _ measuredSize: CGSize) -> Void)?
    var onFontSizeChanged: ((Double) -> Void)?

    init(
        editingItemID: UUID?,
        initialText: String,
        topLeftInCanvas: CGPoint,
        colorPreset: CanvasColorPreset,
        fontSize: Double,
        canvasBounds: CGRect,
        isDark: Bool
    ) {
        self.editingItemID = editingItemID
        self.colorPreset = colorPreset
        self.fontSize = fontSize

        // Keep the box safely inside the canvas bounds even if clicked near the right/bottom edge.
        let clampedX = min(max(topLeftInCanvas.x, 12), max(12, canvasBounds.width - 140))
        let clampedTopY = min(max(topLeftInCanvas.y, 48), max(48, canvasBounds.height - 12))
        self.topLeftInCanvas = CGPoint(x: clampedX, y: clampedTopY)
        self.maxAllowedWidth = min(CanvasTextStyle.maxBoxWidth, max(140, canvasBounds.width - clampedX - 16))

        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: self.maxAllowedWidth - CanvasTextStyle.horizontalInset * 2, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)

        self.textView = CanvasInlineNSTextView(frame: .zero, textContainer: container)
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1.2

        textView.delegate = self
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainerInset = NSSize(
            width: CanvasTextStyle.horizontalInset,
            height: CanvasTextStyle.verticalInset
        )
        textView.string = initialText
        textView.onCommit = { [weak self] in
            self?.commitNow()
        }
        textView.onMarkedTextStateChanged = { [weak self] in
            self?.updatePlaceholderVisibility()
            self?.relayoutForCurrentText()
        }
        textView.onAdjustFontSize = { [weak self] delta in
            guard let self else { return }
            let next = min(max(self.fontSize + delta, 13.0), 44.0)
            guard abs(next - self.fontSize) > 0.05 else { return }
            self.updateStyle(color: self.colorPreset, fontSize: next, isDark: self.isDarkMode)
            self.onFontSizeChanged?(next)
        }

        placeholderLabel.isBezeled = false
        placeholderLabel.drawsBackground = false
        placeholderLabel.isEditable = false
        placeholderLabel.isSelectable = false
        placeholderLabel.lineBreakMode = .byTruncatingTail

        addSubview(placeholderLabel)
        addSubview(textView)

        updateStyle(color: colorPreset, fontSize: fontSize, isDark: isDark)
        updatePlaceholderVisibility()
        relayoutForCurrentText()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var isDarkMode: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    func updateStyle(color: CanvasColorPreset, fontSize: Double, isDark: Bool) {
        self.colorPreset = color
        self.fontSize = fontSize

        let inkColor = CanvasTextStyle.color(for: color, isDark: isDark)
        let font = CanvasTextStyle.font(size: fontSize)
        let attrs = CanvasTextStyle.attributes(
            color: color,
            fontSize: fontSize,
            isDark: isDark,
            withReadabilityShadow: false
        )

        textView.font = font
        textView.textColor = inkColor
        textView.insertionPointColor = inkColor
        textView.typingAttributes = attrs
        if let storage = textView.textStorage, storage.length > 0 {
            storage.addAttributes(attrs, range: NSRange(location: 0, length: storage.length))
        }

        placeholderLabel.font = NSFont.systemFont(ofSize: min(CGFloat(fontSize) * 0.78, 14), weight: .medium)
        placeholderLabel.textColor = (isDark ? NSColor.white : NSColor.black).withAlphaComponent(0.38)

        layer?.backgroundColor = (isDark
            ? NSColor(calibratedRed: 0.07, green: 0.05, blue: 0.14, alpha: 0.54)
            : NSColor(calibratedRed: 0.98, green: 0.97, blue: 1.0, alpha: 0.78)).cgColor
        layer?.borderColor = inkColor.withAlphaComponent(0.68).cgColor

        relayoutForCurrentText()
    }

    func focusAndSelectEnd() {
        window?.makeFirstResponder(textView)
        let len = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: len, length: 0))
    }

    func commitNow() {
        let text = textView.string
        let finalSize = CanvasTextStyle.measureBoxSize(text: text, fontSize: fontSize, maxWidth: maxAllowedWidth)
        onCommit?(editingItemID, text, topLeftInCanvas, colorPreset, fontSize, finalSize)
    }

    func textDidChange(_ notification: Notification) {
        updatePlaceholderVisibility()
        relayoutForCurrentText()
    }

    private func updatePlaceholderVisibility() {
        placeholderLabel.isHidden = !textView.string.isEmpty || textView.hasMarkedText()
    }

    private func relayoutForCurrentText() {
        let measured = CanvasTextStyle.measureBoxSize(
            text: textView.string,
            fontSize: fontSize,
            maxWidth: maxAllowedWidth
        )
        let width: CGFloat
        if textView.string.isEmpty {
            let phSize = placeholderLabel.intrinsicContentSize
            width = min(max(measured.width, phSize.width + CanvasTextStyle.horizontalInset * 2 + 10), maxAllowedWidth)
        } else {
            width = measured.width
        }
        let height = measured.height
        let newOriginY = max(8, topLeftInCanvas.y - height)
        frame = NSRect(x: topLeftInCanvas.x, y: newOriginY, width: width, height: height)
        textView.frame = bounds
        textView.textContainer?.containerSize = NSSize(
            width: max(24, width - CanvasTextStyle.horizontalInset * 2),
            height: .greatestFiniteMagnitude
        )
        let phH = ceil(placeholderLabel.intrinsicContentSize.height)
        placeholderLabel.frame = NSRect(
            x: CanvasTextStyle.horizontalInset + 2,
            y: max(CanvasTextStyle.verticalInset, bounds.height - CanvasTextStyle.verticalInset - phH - 2),
            width: max(20, width - CanvasTextStyle.horizontalInset * 2),
            height: phH
        )
    }
}
