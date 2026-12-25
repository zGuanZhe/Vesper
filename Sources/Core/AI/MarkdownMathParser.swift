import Foundation

/// High-level block segment produced when separating block-level LaTeX math from Markdown prose.
public enum MarkdownMathSegment: Sendable, Equatable {
    case markdown(String)
    case blockMath(String)
}

/// Inline token within a single Markdown line that contains inline LaTeX expressions.
public enum InlineMathToken: Sendable, Equatable {
    case text(String)
    case math(String)
}

/// Pure parser that separates LaTeX math blocks & inline expressions from Markdown while
/// preserving fenced code blocks and inline code spans untouched.
public enum MarkdownMathParser {
    /// Splits Markdown content into alternating `.markdown` and `.blockMath` segments.
    /// Recognizes `$$...$$`, `\[...\]`, and fenced `` ```math `` / `` ```latex `` blocks.
    public static func splitSegments(_ input: String) -> [MarkdownMathSegment] {
        guard !input.isEmpty else { return [] }

        var segments: [MarkdownMathSegment] = []
        var mdBuffer = ""

        func flushMarkdown() {
            let trimmed = mdBuffer.trimmingCharacters(in: .newlines)
            if !trimmed.isEmpty {
                segments.append(.markdown(trimmed))
            }
            mdBuffer = ""
        }

        let chars = Array(input)
        let n = chars.count
        var i = 0
        var atLineStart = true
        var activeFenceChar: Character?
        var activeFenceLength = 0
        var activeFenceIsMath = false
        var fenceBuffer = ""

        while i < n {
            let c = chars[i]

            // Handle inside fenced code block (` ``` ` or `~~~`).
            if let fChar = activeFenceChar {
                if atLineStart {
                    var j = i
                    while j < n && chars[j] == " " && (j - i) < 3 { j += 1 }
                    var k = j
                    while k < n && chars[k] == fChar { k += 1 }
                    let runLen = k - j
                    if runLen >= activeFenceLength {
                        var m = k
                        while m < n && (chars[m] == " " || chars[m] == "\t") { m += 1 }
                        if m == n || chars[m] == "\n" {
                            if activeFenceIsMath {
                                let latex = fenceBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !latex.isEmpty {
                                    flushMarkdown()
                                    segments.append(.blockMath(latex))
                                }
                            } else {
                                mdBuffer.append(contentsOf: chars[i..<min(m + 1, n)])
                            }
                            i = (m < n && chars[m] == "\n") ? m + 1 : m
                            activeFenceChar = nil
                            activeFenceLength = 0
                            activeFenceIsMath = false
                            fenceBuffer = ""
                            atLineStart = true
                            continue
                        }
                    }
                }
                if activeFenceIsMath {
                    fenceBuffer.append(c)
                } else {
                    mdBuffer.append(c)
                }
                atLineStart = (c == "\n")
                i += 1
                continue
            }

            // Detect opening fenced code block at line start.
            if atLineStart && (c == "`" || c == "~") {
                var j = i
                while j < n && chars[j] == c { j += 1 }
                let runLen = j - i
                if runLen >= 3 {
                    var lineEnd = j
                    while lineEnd < n && chars[lineEnd] != "\n" { lineEnd += 1 }
                    let info = String(chars[j..<lineEnd]).trimmingCharacters(in: .whitespaces).lowercased()
                    let isMathFence = (info == "math" || info == "latex")
                    activeFenceChar = c
                    activeFenceLength = runLen
                    activeFenceIsMath = isMathFence
                    fenceBuffer = ""
                    if !isMathFence {
                        mdBuffer.append(contentsOf: chars[i..<min(lineEnd + 1, n)])
                    }
                    i = (lineEnd < n && chars[lineEnd] == "\n") ? lineEnd + 1 : lineEnd
                    atLineStart = true
                    continue
                }
            }

            // Protect inline code spans outside fenced blocks.
            if c == "`" {
                var tickEnd = i
                while tickEnd < n && chars[tickEnd] == "`" { tickEnd += 1 }
                let tickLen = tickEnd - i
                if let closeEnd = findClosingBackticks(chars, from: tickEnd, count: tickLen) {
                    mdBuffer.append(contentsOf: chars[i..<closeEnd])
                    atLineStart = chars[closeEnd - 1] == "\n"
                    i = closeEnd
                    continue
                }
            }

            // Block math: `$$ ... $$` (not escaped `\$`).
            if c == "$" && i + 1 < n && chars[i + 1] == "$" && !isEscaped(chars, at: i) {
                if let closeIdx = findClosingPair(chars, from: i + 2, first: "$", second: "$") {
                    let latex = String(chars[(i + 2)..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !latex.isEmpty {
                        flushMarkdown()
                        segments.append(.blockMath(latex))
                        i = closeIdx + 2
                        atLineStart = (i < n && chars[i - 1] == "\n")
                        continue
                    }
                }
            }

            // Block math: `\[ ... \]`.
            if c == "\\" && i + 1 < n && chars[i + 1] == "[" && !isEscaped(chars, at: i) {
                if let closeIdx = findClosingPair(chars, from: i + 2, first: "\\", second: "]") {
                    let latex = String(chars[(i + 2)..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !latex.isEmpty {
                        flushMarkdown()
                        segments.append(.blockMath(latex))
                        i = closeIdx + 2
                        atLineStart = (i < n && chars[i - 1] == "\n")
                        continue
                    }
                }
            }

            mdBuffer.append(c)
            atLineStart = (c == "\n")
            i += 1
        }

        // Unclosed non-math fence already streamed into mdBuffer; keep unclosed math fence safely as raw text.
        if activeFenceChar != nil && activeFenceIsMath && !fenceBuffer.isEmpty {
            mdBuffer.append(fenceBuffer)
        }
        flushMarkdown()
        return segments
    }

    /// Returns `true` when `line` contains at least one valid inline LaTeX expression (`$...$` or `\(...\)`).
    public static func containsInlineMath(_ text: String) -> Bool {
        guard text.contains("$") || text.contains("\\(") else { return false }
        let tokens = parseInlineMathLine(text)
        return tokens.contains {
            if case .math = $0 { return true }
            return false
        }
    }

    /// Parses a single line into alternating `.text` and `.math` tokens while protecting inline code
    /// spans and avoiding false positives on prices like `$10` or `$20`.
    public static func parseInlineMathLine(_ line: String) -> [InlineMathToken] {
        guard !line.isEmpty else { return [] }
        let chars = Array(line)
        let n = chars.count
        var i = 0
        var textBuf = ""
        var tokens: [InlineMathToken] = []

        func flushText() {
            if !textBuf.isEmpty {
                tokens.append(.text(textBuf))
                textBuf = ""
            }
        }

        while i < n {
            let c = chars[i]

            // Protect inline code spans.
            if c == "`" {
                var tickEnd = i
                while tickEnd < n && chars[tickEnd] == "`" { tickEnd += 1 }
                let tickLen = tickEnd - i
                if let closeEnd = findClosingBackticks(chars, from: tickEnd, count: tickLen) {
                    textBuf.append(contentsOf: chars[i..<closeEnd])
                    i = closeEnd
                    continue
                }
            }

            // Inline math: `\(...\)`.
            if c == "\\" && i + 1 < n && chars[i + 1] == "(" && !isEscaped(chars, at: i) {
                if let closeIdx = findClosingPair(chars, from: i + 2, first: "\\", second: ")") {
                    let latex = String(chars[(i + 2)..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !latex.isEmpty {
                        flushText()
                        tokens.append(.math(latex))
                        i = closeIdx + 2
                        continue
                    }
                }
            }

            // Inline math: `$...$` (single `$`, non-whitespace inside delimiters, not immediately followed by digit).
            if c == "$" && !isEscaped(chars, at: i) {
                let isDouble = (i + 1 < n && chars[i + 1] == "$")
                if !isDouble && i + 1 < n && !chars[i + 1].isWhitespace {
                    if let closeIdx = findClosingSingleDollar(chars, from: i + 1) {
                        let inner = String(chars[(i + 1)..<closeIdx])
                        if !inner.isEmpty && !(closeIdx > i + 1 && chars[closeIdx - 1].isWhitespace) {
                            let nextIsDigit = (closeIdx + 1 < n && chars[closeIdx + 1].isNumber)
                            if !nextIsDigit {
                                flushText()
                                tokens.append(.math(inner))
                                i = closeIdx + 1
                                continue
                            }
                        }
                    }
                }
            }

            textBuf.append(c)
            i += 1
        }

        flushText()
        return tokens
    }

    // MARK: - Helpers

    private static func isEscaped(_ chars: [Character], at index: Int) -> Bool {
        var backslashes = 0
        var p = index - 1
        while p >= 0 && chars[p] == "\\" {
            backslashes += 1
            p -= 1
        }
        return backslashes % 2 == 1
    }

    private static func findClosingBackticks(_ chars: [Character], from start: Int, count: Int) -> Int? {
        let n = chars.count
        var i = start
        while i < n {
            if chars[i] == "`" {
                var end = i
                while end < n && chars[end] == "`" { end += 1 }
                if end - i == count {
                    return end
                }
                i = end
            } else {
                i += 1
            }
        }
        return nil
    }

    private static func findClosingPair(_ chars: [Character], from start: Int, first: Character, second: Character) -> Int? {
        let n = chars.count
        var i = start
        while i + 1 < n {
            if chars[i] == first && chars[i + 1] == second && !isEscaped(chars, at: i) {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func findClosingSingleDollar(_ chars: [Character], from start: Int) -> Int? {
        let n = chars.count
        var i = start
        while i < n {
            let ch = chars[i]
            if ch == "\n" {
                return nil
            }
            if ch == "$" && !isEscaped(chars, at: i) {
                return i
            }
            i += 1
        }
        return nil
    }
}
