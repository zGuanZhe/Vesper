import AppKit
import SwiftUI
@_spi(Textual) import SwiftUIMath
import Textual
import VesperCore

/// Renders Markdown alongside crisp LaTeX formulas using `SwiftUIMath` directly in `.multicolor(base:)`
/// mode, completely bypassing `Textual`'s nested `Canvas` symbol path (which draws blank formulas on macOS).
struct MarkdownMathView: View {
    let markdown: String
    @Environment(\.colorScheme) private var colorScheme

    private var mathColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.94)
            : Color(red: 0.14, green: 0.11, blue: 0.22)
    }

    var body: some View {
        let segments = MarkdownMathParser.splitSegments(markdown)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .blockMath(let latex):
                    BlockMathFormulaView(latex: latex, color: mathColor)
                case .markdown(let chunk):
                    MarkdownChunkWithInlineMathView(
                        markdown: chunk,
                        isDark: colorScheme == .dark,
                        mathColor: mathColor
                    )
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BlockMathFormulaView: View {
    let latex: String
    let color: Color

    var body: some View {
        let normalized = MarkdownMathParser.normalizeLatex(latex)
        let font = Math.Font(name: .latinModern, size: 15.5)
        let bounds = Math.typographicBounds(for: normalized, fitting: .unspecified, font: font, style: .display)

        if bounds.width > 0.1 && (bounds.ascent + bounds.descent) > 0.1 {
            ScrollView(.horizontal, showsIndicators: false) {
                Math(normalized)
                    .mathFont(font)
                    .mathTypesettingStyle(.display)
                    .mathRenderingMode(.multicolor(base: color))
                    .fixedSize()
                    .padding(.vertical, 6)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 260, alignment: .center)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        } else {
            Text(latex)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(color)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

private struct MarkdownChunkWithInlineMathView: View {
    let markdown: String
    let isDark: Bool
    let mathColor: Color

    private enum SubBlock {
        case structured(String)
        case inlineMathLine(String)
    }

    var body: some View {
        if !MarkdownMathParser.containsInlineMath(markdown) {
            structuredText(markdown)
        } else {
            let blocks = splitLinesRespectingFences(markdown)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .structured(let md):
                        structuredText(md)
                    case .inlineMathLine(let line):
                        InlineMathMarkdownLineView(line: line, isDark: isDark, mathColor: mathColor)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func structuredText(_ chunk: String) -> some View {
        StructuredText(markdown: chunk, syntaxExtensions: [])
            .textual.structuredTextStyle(.default)
            .textual.textSelection(.enabled)
            .font(.system(size: 13))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func isListItemLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
            return true
        }
        return trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) != nil
    }

    private func splitLinesRespectingFences(_ text: String) -> [SubBlock] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let n = lines.count

        // First pass: mark lines that are inside fenced code blocks vs inline-math lines,
        // and promote entire contiguous list runs whenever ANY item in the list contains inline math
        // so all numbered/bulleted items share identical markers and leading indentation.
        var inFenceFlags = [Bool](repeating: false, count: n)
        var routeInline = [Bool](repeating: false, count: n)
        var inFence = false
        var fenceChar: Character = "`"

        for i in 0..<n {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker = trimmed.first!
                if !inFence {
                    inFence = true
                    fenceChar = marker
                } else if marker == fenceChar {
                    inFence = false
                }
                inFenceFlags[i] = true
                continue
            }
            inFenceFlags[i] = inFence
            if !inFence && MarkdownMathParser.containsInlineMath(lines[i]) {
                routeInline[i] = true
            }
        }

        // Promote contiguous list blocks (allowing single blank lines between items) if any item has math.
        var idx = 0
        while idx < n {
            if !inFenceFlags[idx] && Self.isListItemLine(lines[idx]) {
                let start = idx
                var end = idx
                var hasMathInList = routeInline[idx]
                var cursor = idx + 1
                while cursor < n {
                    if inFenceFlags[cursor] { break }
                    let trimmed = lines[cursor].trimmingCharacters(in: .whitespaces)
                    if Self.isListItemLine(lines[cursor]) {
                        end = cursor
                        if routeInline[cursor] { hasMathInList = true }
                        cursor += 1
                    } else if trimmed.isEmpty, cursor + 1 < n, !inFenceFlags[cursor + 1], Self.isListItemLine(lines[cursor + 1]) {
                        cursor += 1
                    } else {
                        break
                    }
                }
                if hasMathInList {
                    for k in start...end where !lines[k].trimmingCharacters(in: .whitespaces).isEmpty {
                        routeInline[k] = true
                    }
                }
                idx = end + 1
            } else {
                idx += 1
            }
        }

        var result: [SubBlock] = []
        var structuredBuf: [String] = []

        func flushStructured() {
            let joined = structuredBuf.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty {
                result.append(.structured(joined))
            }
            structuredBuf.removeAll()
        }

        for i in 0..<n {
            if routeInline[i] {
                flushStructured()
                result.append(.inlineMathLine(lines[i]))
            } else {
                structuredBuf.append(lines[i])
            }
        }
        flushStructured()
        return result
    }
}

private struct InlineMathMarkdownLineView: View {
    let line: String
    let isDark: Bool
    let mathColor: Color

    var body: some View {
        let parsed = parseLinePrefix(line)

        switch parsed.kind {
        case .bullet(let indent):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("•")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.85))
                buildCompositeText(parsed.content, fontSize: 13, weight: .regular)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 8 + CGFloat(indent) * 14)
        case .numbered(let marker, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.primary.opacity(0.85))
                buildCompositeText(parsed.content, fontSize: 13, weight: .regular)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 6 + CGFloat(indent) * 14)
        case .heading(let level):
            let size: CGFloat = level <= 2 ? 14.5 : 13.5
            buildCompositeText(parsed.content, fontSize: size, weight: .semibold)
                .padding(.top, 2)
        case .quote:
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(GlassTokens.softLilac.opacity(0.55))
                    .frame(width: 2.5)
                buildCompositeText(parsed.content, fontSize: 13, weight: .regular)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .paragraph:
            buildCompositeText(parsed.content, fontSize: 13, weight: .regular)
        }
    }

    private enum LineKind {
        case paragraph
        case bullet(indent: Int)
        case numbered(String, indent: Int)
        case heading(level: Int)
        case quote
    }

    private func parseLinePrefix(_ raw: String) -> (kind: LineKind, content: String) {
        let leadingSpaces = raw.prefix { $0 == " " }.count
        let indent = leadingSpaces / 2
        let trimmed = raw.trimmingCharacters(in: .whitespaces)

        if trimmed.hasPrefix("#") {
            let hashes = trimmed.prefix { $0 == "#" }.count
            if hashes <= 6 {
                let rest = trimmed.dropFirst(hashes)
                if rest.first == " " {
                    return (.heading(level: hashes), String(rest.dropFirst()))
                }
            }
        }
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
            return (.bullet(indent: indent), String(trimmed.dropFirst(2)))
        }
        if trimmed.hasPrefix("> ") {
            return (.quote, String(trimmed.dropFirst(2)))
        }
        if let dotRange = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
            let marker = String(trimmed[dotRange]).trimmingCharacters(in: .whitespaces)
            return (.numbered(marker, indent: indent), String(trimmed[dotRange.upperBound...]))
        }
        return (.paragraph, trimmed)
    }

    @MainActor
    private func buildCompositeText(_ content: String, fontSize: CGFloat, weight: Font.Weight) -> Text {
        let tokens = MarkdownMathParser.parseInlineMathLine(content)

        // Replace each math token with a pure-ASCII alphanumeric placeholder so `AttributedString(markdown:)`
        // parses `**...$math$...**` bold/italic spans across math boundaries without ever leaking literal `**`.
        var mathExpressions: [String] = []
        var markdownWithPlaceholders = ""
        for token in tokens {
            switch token {
            case .text(let str):
                markdownWithPlaceholders.append(str)
            case .math(let latex):
                let idx = mathExpressions.count
                mathExpressions.append(latex)
                markdownWithPlaceholders.append("VESPERMATHSLOT\(idx)END")
            }
        }

        let parsedAttr: AttributedString
        if let attr = try? AttributedString(
            markdown: markdownWithPlaceholders,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            parsedAttr = attr
        } else {
            parsedAttr = AttributedString(markdownWithPlaceholders)
        }

        var composed = Text("")
        for run in parsedAttr.runs {
            let runSub = parsedAttr[run.range]
            let rawText = String(runSub.characters)
            guard rawText.contains("VESPERMATHSLOT") else {
                let piece = Text(AttributedString(runSub))
                composed = Text("\(composed)\(piece)")
                continue
            }

            // Split the run around `VESPERMATHSLOT<n>END` placeholders while preserving its attributes.
            var searchStart = rawText.startIndex
            while searchStart < rawText.endIndex {
                guard let tagRange = rawText.range(
                    of: #"VESPERMATHSLOT(\d+)END"#,
                    options: .regularExpression,
                    range: searchStart..<rawText.endIndex
                ) else {
                    let tail = String(rawText[searchStart...])
                    if !tail.isEmpty {
                        var tailAttr = AttributedString(tail)
                        tailAttr.mergeAttributes(run.attributes, mergePolicy: .keepNew)
                        let piece = Text(tailAttr)
                        composed = Text("\(composed)\(piece)")
                    }
                    break
                }

                if tagRange.lowerBound > searchStart {
                    let prefix = String(rawText[searchStart..<tagRange.lowerBound])
                    var prefixAttr = AttributedString(prefix)
                    prefixAttr.mergeAttributes(run.attributes, mergePolicy: .keepNew)
                    let piece = Text(prefixAttr)
                    composed = Text("\(composed)\(piece)")
                }

                let tagStr = String(rawText[tagRange])
                let numStr = tagStr
                    .replacingOccurrences(of: "VESPERMATHSLOT", with: "")
                    .replacingOccurrences(of: "END", with: "")
                if let idx = Int(numStr), idx >= 0, idx < mathExpressions.count {
                    let latex = mathExpressions[idx]
                    if let rendered = InlineMathImageCache.shared.render(
                        latex: latex,
                        fontSize: fontSize + 0.5,
                        isDark: isDark,
                        color: mathColor
                    ) {
                        let mathPiece = Text(Image(nsImage: rendered.image))
                            .baselineOffset(-rendered.descent)
                        composed = Text("\(composed)\(mathPiece)")
                    } else {
                        let fallbackPiece = Text(latex).italic()
                        composed = Text("\(composed)\(fallbackPiece)")
                    }
                }
                searchStart = tagRange.upperBound
            }
        }

        return composed
            .font(.system(size: fontSize, weight: weight))
            .foregroundColor(mathColor)
    }
}

/// Memoizes crisp @2x inline LaTeX snapshots rendered outside `Textual`'s nested `Canvas` pipeline.
@MainActor
private final class InlineMathImageCache {
    static let shared = InlineMathImageCache()

    struct RenderedMath {
        let image: NSImage
        let descent: CGFloat
    }

    private final class Box {
        let value: RenderedMath
        init(_ value: RenderedMath) { self.value = value }
    }

    private let cache = NSCache<NSString, Box>()

    private init() {
        cache.countLimit = 256
    }

    func render(latex: String, fontSize: CGFloat, isDark: Bool, color: Color) -> RenderedMath? {
        let normalized = MarkdownMathParser.normalizeLatex(latex)
        let key = "\(isDark ? "D" : "L")|\(String(format: "%.1f", fontSize))|\(normalized)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit.value
        }

        let font = Math.Font(name: .latinModern, size: fontSize)
        // Populates SwiftUIMath's DisplayProvider cache for BOTH `proposedWidth: 0` and
        // `proposedWidth: bounds.width.halfPointRounded()` (the exact unwrapped single-line displayNode).
        let bounds = Math.typographicBounds(for: normalized, fitting: .unspecified, font: font, style: .text)
        guard bounds.width > 0.1, (bounds.ascent + bounds.descent) > 0.1 else {
            return nil
        }

        // CRITICAL: Never apply `.frame(width: ceil(bounds.width + 1))` directly to `Math(...)`!
        // A slightly larger non-zero width misses `DisplayProvider`'s unwrapped secondaryKey and
        // triggers `Typesetter`'s inter-atom line wrapping, slicing formulas like `x^\top M x > 0`
        // or `M = L L^\top` in half vertically. Keeping `Math` at its natural `.fixedSize()` and
        // adding padding OUTSIDE guarantees an exact cache hit with generous edge headroom.
        let padH: CGFloat = 1.5
        let padV: CGFloat = 2.0
        let scale: CGFloat = 2.0
        let view = Math(normalized)
            .mathFont(font)
            .mathTypesettingStyle(.text)
            .mathRenderingMode(.multicolor(base: color))
            .fixedSize()
            .padding(.horizontal, padH)
            .padding(.vertical, padV)

        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let cgImage = renderer.cgImage else {
            return nil
        }

        var logicalWidth = CGFloat(cgImage.width) / scale
        var logicalHeight = CGFloat(cgImage.height) / scale
        var scaleRatio: CGFloat = 1.0
        let maxInlineWidth: CGFloat = 335.0
        if logicalWidth > maxInlineWidth {
            scaleRatio = maxInlineWidth / logicalWidth
            logicalWidth = maxInlineWidth
            logicalHeight *= scaleRatio
        }

        let img = NSImage(cgImage: cgImage, size: CGSize(width: logicalWidth, height: logicalHeight))
        let result = RenderedMath(image: img, descent: (bounds.descent + padV) * scaleRatio)
        cache.setObject(Box(result), forKey: key)
        return result
    }
}
