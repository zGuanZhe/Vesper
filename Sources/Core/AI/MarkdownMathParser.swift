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

    /// Normalizes common LLM-emitted LaTeX macros, environments, sizing prefixes, primes, and Unicode math
    /// characters into the exact subset supported natively by `SwiftUIMath` (`AtomFactory` & `Parser`),
    /// preventing fallback to raw italic LaTeX strings.
    public static func normalizeLatex(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }

        // 1. Replace common Unicode math symbols inside math mode (which SwiftUIMath skips outside \text{}).
        let unicodeMap: [(String, String)] = [
            ("⊤", "\\top "),
            ("⊥", "\\bot "),
            ("×", "\\times "),
            ("÷", "\\div "),
            ("±", "\\pm "),
            ("·", "\\cdot "),
            ("−", "-"),
            ("≤", "\\leq "),
            ("≥", "\\geq "),
            ("≠", "\\neq "),
            ("≈", "\\approx "),
            ("≡", "\\equiv "),
            ("∈", "\\in "),
            ("∉", "\\notin "),
            ("⊂", "\\subset "),
            ("⊆", "\\subseteq "),
            ("∪", "\\cup "),
            ("∩", "\\cap "),
            ("∞", "\\infty "),
            ("→", "\\rightarrow "),
            ("←", "\\leftarrow "),
            ("↔", "\\leftrightarrow "),
            ("⇒", "\\Rightarrow "),
            ("⇔", "\\Leftrightarrow "),
            ("∀", "\\forall "),
            ("∃", "\\exists "),
            ("∇", "\\nabla "),
            ("∂", "\\partial "),
            ("‖", "\\|"),
            ("′", "'"),
            ("ℝ", "\\mathbb{R}"),
            ("ℂ", "\\mathbb{C}"),
            ("ℕ", "\\mathbb{N}"),
            ("ℤ", "\\mathbb{Z}"),
            ("ℚ", "\\mathbb{Q}")
        ]
        for (u, tex) in unicodeMap where s.contains(u) {
            s = s.replacingOccurrences(of: u, with: tex)
        }

        // 2. Normalize unsupported LaTeX environments into SwiftUIMath's supported environments.
        let envRenames: [(String, String)] = [
            ("align*", "aligned"),
            ("align", "aligned"),
            ("aligned*", "aligned"),
            ("flalign*", "aligned"),
            ("flalign", "aligned"),
            ("gather*", "gather"),
            ("cases*", "cases")
        ]
        for (oldEnv, newEnv) in envRenames {
            s = s.replacingOccurrences(of: "\\begin{\(oldEnv)}", with: "\\begin{\(newEnv)}")
            s = s.replacingOccurrences(of: "\\end{\(oldEnv)}", with: "\\end{\(newEnv)}")
        }
        // Strip outer equation wrappers cleanly.
        for eqEnv in ["equation*", "equation"] {
            s = s.replacingOccurrences(of: "\\begin{\(eqEnv)}", with: "")
            s = s.replacingOccurrences(of: "\\end{\(eqEnv)}", with: "")
        }
        // Convert \begin{array}{colSpec} ... \end{array} -> \begin{matrix} ... \end{matrix}.
        s = replaceArrayEnvironment(s)

        // 3. Remove unsupported tag/label/phantom commands with balanced brace arguments.
        for cmd in ["tag*", "tag", "label", "phantom", "hphantom", "vphantom"] {
            s = transformBracedCommand(s, command: cmd, argCount: 1) { _ in "" }
        }

        // 4. Rewrite braced commands not natively implemented by SwiftUIMath.
        s = transformBracedCommand(s, command: "operatorname*", argCount: 1) { args in
            "\\mathrm{\(args[0])}"
        }
        s = transformBracedCommand(s, command: "operatorname", argCount: 1) { args in
            "\\mathrm{\(args[0])}"
        }
        for unwrapCmd in ["boxed", "cancel", "bcancel", "xcancel"] {
            s = transformBracedCommand(s, command: unwrapCmd, argCount: 1) { args in
                "{\(args[0])}"
            }
        }
        s = transformBracedCommand(s, command: "overset", argCount: 2) { args in
            "{\(args[1])}^{\(args[0])}"
        }
        s = transformBracedCommand(s, command: "stackrel", argCount: 2) { args in
            "{\(args[1])}^{\(args[0])}"
        }
        s = transformBracedCommand(s, command: "underset", argCount: 2) { args in
            "{\(args[1])}_{\(args[0])}"
        }
        s = transformBracedCommand(s, command: "xrightarrow", argCount: 1, allowOptionalBracket: true) { _ in
            "\\rightarrow "
        }
        s = transformBracedCommand(s, command: "xleftarrow", argCount: 1, allowOptionalBracket: true) { _ in
            "\\leftarrow "
        }

        // 5. Strip unsupported delimiter sizing prefixes & line-numbering/break commands.
        s = replaceRegex(s, pattern: #"\\(?:[Bb]igg?[lrm]?|middle|nonumber|notag|allowbreak)(?![A-Za-z])"#, with: "")

        // 6. Rewrite unsupported command aliases (matching command token boundaries strictly).
        let commandAliases: [(String, String)] = [
            ("lVert", "\\|"),
            ("rVert", "\\|"),
            ("lvert", "|"),
            ("rvert", "|"),
            ("boldsymbol", "\\bm"),
            ("pmb", "\\bm"),
            ("mathscr", "\\mathcal"),
            ("mathbbm", "\\mathbb"),
            ("mbox", "\\text"),
            ("hbox", "\\text"),
            ("textnormal", "\\text"),
            ("leqslant", "\\leq"),
            ("leqq", "\\leq"),
            ("geqslant", "\\geq"),
            ("geqq", "\\geq"),
            ("varnothing", "\\emptyset"),
            ("dotsb", "\\cdots"),
            ("dotsm", "\\cdots"),
            ("dotsc", "\\ldots"),
            ("dotsi", "\\ldots"),
            ("dotso", "\\ldots"),
            ("dots", "\\ldots"),
            ("impliedby", "\\Longleftarrow"),
            ("hookrightarrow", "\\rightarrow"),
            ("twoheadrightarrow", "\\rightarrow"),
            ("leadsto", "\\rightarrow"),
            ("rightsquigarrow", "\\rightarrow"),
            ("coloneqq", ":="),
            ("coloneq", ":="),
            ("eqqcolon", "=:"),
            ("eqcolon", "=:"),
            ("triangleq", "\\doteq"),
            ("lesssim", "\\leq"),
            ("lessapprox", "\\leq"),
            ("gtrsim", "\\geq"),
            ("gtrapprox", "\\geq"),
            ("subsetneq", "\\subset"),
            ("supsetneq", "\\supset"),
            ("smallsetminus", "\\setminus"),
            ("blacksquare", "\\square"),
            ("qed", "\\square"),
            ("therefore", "\\text{∴}"),
            ("because", "\\text{∵}"),
            ("argmin", "\\mathrm{argmin}"),
            ("argmax", "\\mathrm{argmax}"),
            ("sgn", "\\mathrm{sgn}"),
            ("rank", "\\mathrm{rank}"),
            ("diag", "\\mathrm{diag}"),
            ("tr", "\\mathrm{tr}"),
            ("thinspace", "\\,"),
            ("medspace", "\\>"),
            ("thickspace", "\\;"),
            ("enspace", "\\quad")
        ]
        for (cmd, replacement) in commandAliases {
            if s.contains("\\\(cmd)") {
                s = replaceCommandToken(s, command: cmd, replacement: replacement)
            }
        }
        // Spacing shortcut \: -> \>
        if s.contains("\\:") {
            s = s.replacingOccurrences(of: "\\:", with: "\\>")
        }

        // 7. Convert ASCII primes (`f'(x)`, `f''(x)`) into explicit `^{\prime}` outside `\text{...}`
        // since SwiftUIMath drops bare `'` in math mode.
        if s.contains("'") {
            s = normalizePrimes(s)
        }

        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Helpers

    private static func replaceRegex(_ input: String, pattern: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let range = NSRange(input.startIndex..., in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: replacement)
    }

    private static func replaceCommandToken(_ input: String, command: String, replacement: String) -> String {
        let chars = Array(input)
        let cmdChars = Array(command)
        let n = chars.count
        let m = cmdChars.count
        var out = ""
        out.reserveCapacity(n + 16)
        var i = 0
        while i < n {
            if chars[i] == "\\" && !isEscaped(chars, at: i) && i + 1 + m <= n {
                var matched = true
                for k in 0..<m {
                    if chars[i + 1 + k] != cmdChars[k] {
                        matched = false
                        break
                    }
                }
                let nextIdx = i + 1 + m
                let boundaryOK = nextIdx == n || !chars[nextIdx].isLetter
                if matched && boundaryOK {
                    out.append(replacement)
                    // Preserve delimiter separation if replacement ends with a letter and next char is a letter.
                    if let lastRep = replacement.last, lastRep.isLetter,
                       nextIdx < n, chars[nextIdx].isLetter {
                        out.append(" ")
                    }
                    i = nextIdx
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func replaceArrayEnvironment(_ input: String) -> String {
        guard input.contains("\\begin{array}") else { return input }
        var s = transformBracedCommand(input, command: "begin{array}", argCount: 1) { _ in
            "\\begin{matrix}"
        }
        s = s.replacingOccurrences(of: "\\end{array}", with: "\\end{matrix}")
        return s
    }

    private static func transformBracedCommand(
        _ input: String,
        command: String,
        argCount: Int,
        allowOptionalBracket: Bool = false,
        transform: ([String]) -> String
    ) -> String {
        let needle = "\\" + command
        guard input.contains(needle) else { return input }
        let chars = Array(input)
        let cmdChars = Array(needle)
        let n = chars.count
        let m = cmdChars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            if i + m <= n && chars[i] == "\\" && !isEscaped(chars, at: i) {
                var matched = true
                for k in 0..<m {
                    if chars[i + k] != cmdChars[k] {
                        matched = false
                        break
                    }
                }
                let afterCmd = i + m
                let lastCmdIsLetter = cmdChars.last?.isLetter ?? false
                let boundaryOK = !lastCmdIsLetter || afterCmd == n || (!chars[afterCmd].isLetter && chars[afterCmd] != "*")
                if matched && boundaryOK {
                    var cursor = afterCmd
                    while cursor < n && chars[cursor].isWhitespace { cursor += 1 }
                    if allowOptionalBracket && cursor < n && chars[cursor] == "[" {
                        if let closeBracket = findMatchingDelimiter(chars, from: cursor, open: "[", close: "]") {
                            cursor = closeBracket + 1
                            while cursor < n && chars[cursor].isWhitespace { cursor += 1 }
                        }
                    }
                    var args: [String] = []
                    var ok = true
                    for _ in 0..<argCount {
                        while cursor < n && chars[cursor].isWhitespace { cursor += 1 }
                        guard cursor < n else { ok = false; break }
                        if chars[cursor] == "{" {
                            guard let closeBrace = findMatchingDelimiter(chars, from: cursor, open: "{", close: "}") else {
                                ok = false
                                break
                            }
                            args.append(String(chars[(cursor + 1)..<closeBrace]))
                            cursor = closeBrace + 1
                        } else {
                            // Single-character or single-command argument (e.g. \overset{a}=)
                            if chars[cursor] == "\\" {
                                var end = cursor + 1
                                while end < n && chars[end].isLetter { end += 1 }
                                if end == cursor + 1 && end < n { end += 1 }
                                args.append(String(chars[cursor..<end]))
                                cursor = end
                            } else {
                                args.append(String(chars[cursor]))
                                cursor += 1
                            }
                        }
                    }
                    if ok && args.count == argCount {
                        out.append(transform(args))
                        i = cursor
                        continue
                    }
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func findMatchingDelimiter(_ chars: [Character], from openIndex: Int, open: Character, close: Character) -> Int? {
        let n = chars.count
        var depth = 0
        var i = openIndex
        while i < n {
            if chars[i] == open && !isEscaped(chars, at: i) {
                depth += 1
            } else if chars[i] == close && !isEscaped(chars, at: i) {
                depth -= 1
                if depth == 0 {
                    return i
                }
            }
            i += 1
        }
        return nil
    }

    private static func normalizePrimes(_ input: String) -> String {
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n + 16)
        var i = 0
        while i < n {
            // Preserve apostrophes verbatim inside \text{...}.
            if chars[i] == "\\" && i + 5 <= n && String(chars[i..<(i + 5)]) == "\\text" {
                var j = i + 5
                while j < n && chars[j].isWhitespace { j += 1 }
                if j < n && chars[j] == "{",
                   let closeBrace = findMatchingDelimiter(chars, from: j, open: "{", close: "}") {
                    out.append(contentsOf: chars[i...closeBrace])
                    i = closeBrace + 1
                    continue
                }
            }
            if chars[i] == "'" && !isEscaped(chars, at: i) {
                var end = i
                while end < n && chars[end] == "'" { end += 1 }
                let count = end - i
                let primes = String(repeating: "\\prime", count: count)
                // Combine with an immediately following superscript (`x'^2` -> `x^{\prime 2}`).
                if end < n && chars[end] == "^" {
                    let afterCaret = end + 1
                    if afterCaret < n && chars[afterCaret] == "{",
                       let closeBrace = findMatchingDelimiter(chars, from: afterCaret, open: "{", close: "}") {
                        let expBody = String(chars[(afterCaret + 1)..<closeBrace])
                        out.append("^{\(primes) \(expBody)}")
                        i = closeBrace + 1
                        continue
                    } else if afterCaret < n {
                        out.append("^{\(primes) \(chars[afterCaret])}")
                        i = afterCaret + 1
                        continue
                    }
                }
                out.append("^{\(primes)}")
                i = end
                continue
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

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
