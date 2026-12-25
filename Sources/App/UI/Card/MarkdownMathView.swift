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
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BlockMathFormulaView: View {
    let latex: String
    let color: Color

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Math(latex)
                .mathFont(.init(name: .latinModern, size: 15.5))
                .mathTypesettingStyle(.display)
                .mathRenderingMode(.multicolor(base: color))
                .padding(.vertical, 6)
                .padding(.horizontal, 6)
                .frame(minWidth: 260, alignment: .center)
        }
        .frame(maxWidth: .infinity, alignment: .center)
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

    private func splitLinesRespectingFences(_ text: String) -> [SubBlock] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var result: [SubBlock] = []
        var structuredBuf: [String] = []
        var inFence = false
        var fenceChar: Character = "`"

        func flushStructured() {
            let joined = structuredBuf.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty {
                result.append(.structured(joined))
            }
            structuredBuf.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker = trimmed.first!
                if !inFence {
                    inFence = true
                    fenceChar = marker
                } else if marker == fenceChar {
                    inFence = false
                }
                structuredBuf.append(line)
                continue
            }
            if !inFence && MarkdownMathParser.containsInlineMath(line) {
                flushStructured()
                result.append(.inlineMathLine(line))
            } else {
                structuredBuf.append(line)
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
        let richText = buildCompositeText(parsed.content)

        switch parsed.kind {
        case .bullet(let indent):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.85))
                richText
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, CGFloat(indent) * 12)
        case .numbered(let marker, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(marker)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.primary.opacity(0.85))
                richText
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, CGFloat(indent) * 12)
        case .heading(let level):
            let size: CGFloat = level <= 2 ? 14.5 : 13.5
            richText
                .font(.system(size: size, weight: .semibold))
                .padding(.top, 2)
        case .quote:
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(GlassTokens.softLilac.opacity(0.55))
                    .frame(width: 2.5)
                richText
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .paragraph:
            richText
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
    private func buildCompositeText(_ content: String) -> Text {
        let tokens = MarkdownMathParser.parseInlineMathLine(content)
        var composed = Text("")
        for token in tokens {
            switch token {
            case .text(let str):
                if let attr = try? AttributedString(
                    markdown: str,
                    options: AttributedString.MarkdownParsingOptions(
                        interpretedSyntax: .inlineOnlyPreservingWhitespace
                    )
                ) {
                    composed = composed + Text(attr)
                } else {
                    composed = composed + Text(str)
                }
            case .math(let latex):
                if let rendered = InlineMathImageCache.shared.render(
                    latex: latex,
                    fontSize: 13.5,
                    isDark: isDark,
                    color: mathColor
                ) {
                    composed = composed + Text(Image(nsImage: rendered.image))
                        .baselineOffset(-rendered.descent)
                } else {
                    composed = composed + Text(latex).italic()
                }
            }
        }
        return composed
            .font(.system(size: 13))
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
        let key = "\(isDark ? "D" : "L")|\(String(format: "%.1f", fontSize))|\(latex)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit.value
        }

        let font = Math.Font(name: .latinModern, size: fontSize)
        let bounds = Math.typographicBounds(for: latex, fitting: .unspecified, font: font, style: .text)
        guard bounds.width > 0.1, (bounds.ascent + bounds.descent) > 0.1 else {
            return nil
        }

        let view = Math(latex)
            .mathFont(font)
            .mathTypesettingStyle(.text)
            .mathRenderingMode(.multicolor(base: color))
            .frame(width: ceil(bounds.width + 1.0), height: ceil(bounds.ascent + bounds.descent + 1.0))

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let img = renderer.nsImage else {
            return nil
        }
        img.size = CGSize(width: ceil(bounds.width + 1.0), height: ceil(bounds.ascent + bounds.descent + 1.0))
        let result = RenderedMath(image: img, descent: bounds.descent)
        cache.setObject(Box(result), forKey: key)
        return result
    }
}
