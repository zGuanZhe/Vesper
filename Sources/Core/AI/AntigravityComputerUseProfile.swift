import Foundation

public struct AntigravityCUEnvironmentStatus: Sendable, Equatable {
    public let agyBinaryInstalled: Bool
    public let codexPlusInstalled: Bool
    public let leanAgentProfileInstalled: Bool

    public init(
        agyBinaryInstalled: Bool,
        codexPlusInstalled: Bool,
        leanAgentProfileInstalled: Bool
    ) {
        self.agyBinaryInstalled = agyBinaryInstalled
        self.codexPlusInstalled = codexPlusInstalled
        self.leanAgentProfileInstalled = leanAgentProfileInstalled
    }

    public var isReadyForComputerUse: Bool {
        agyBinaryInstalled && codexPlusInstalled
    }

    public var statusSummary: String {
        if !agyBinaryInstalled {
            return "未检测到 Antigravity CLI（/opt/homebrew/bin/agy）"
        }
        if !codexPlusInstalled {
            return "未检测到 Codex++.app（codex-plus-cu 操控引擎）"
        }
        return leanAgentProfileInstalled
            ? "操控模式就绪 · 轻量 vesper-cu + codex-plus-cu 已配置"
            : "操控引擎就绪 · 首次使用时自动写入 vesper-cu 轻量配置"
    }
}

/// Manages Vesper's dedicated lightweight Antigravity Computer Use agent (`vesper-cu`),
/// session settings overrides, protocol directive stripping, and manual takeover detection.
public enum AntigravityComputerUseProfile {
    public static let agentName = "vesper-cu"
    public static let profileVersionMarker = "<!-- vesper-cu-profile:v3 -->"
    public static let codexPlusAppPath = "/Applications/Codex++.app"
    public static let codexPlusBinaryPath = "/Applications/Codex++.app/Contents/MacOS/CodexPlusPlus"

    public static var defaultAgentFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/config/agents/\(agentName)/agent.md")
    }

    public static func sessionSettingsJSON(autoApprove: Bool) -> String {
        let permission = autoApprove ? "always-proceed" : "request-review"
        return #"{"toolPermission":"\#(permission)","notifications":false,"showTips":false,"showFeedbackSurvey":false}"#
    }

    /// Ensures `~/.gemini/config/agents/vesper-cu/agent.md` is installed and up to date.
    /// If the user removes the version marker comment to customize the prompt manually,
    /// their custom file is preserved untouched.
    @discardableResult
    public static func ensureInstalled(at fileURL: URL = defaultAgentFileURL) -> Bool {
        let fm = FileManager.default
        if let existing = try? String(contentsOf: fileURL, encoding: .utf8) {
            if existing.contains(profileVersionMarker) {
                return true
            }
            if !existing.contains("<!-- vesper-cu-profile:") {
                // Respect user-customized profile without our auto-managed marker.
                return true
            }
        }

        do {
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try defaultAgentMarkdown.write(to: fileURL, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    public static func checkEnvironment(
        agyBinaryPath: String = AppSettings.defaultAntigravityBinary,
        codexPlusBinaryPath: String = Self.codexPlusBinaryPath,
        agentFileURL: URL = defaultAgentFileURL
    ) -> AntigravityCUEnvironmentStatus {
        let fm = FileManager.default
        return AntigravityCUEnvironmentStatus(
            agyBinaryInstalled: fm.isExecutableFile(atPath: agyBinaryPath),
            codexPlusInstalled: fm.isExecutableFile(atPath: codexPlusBinaryPath),
            leanAgentProfileInstalled: fm.fileExists(atPath: agentFileURL.path)
        )
    }

    /// Removes internal CUA protocol directives such as `::browser-complete{title="..."}`
    /// so they never leak into Vesper chat bubbles or TTS playback.
    public static func stripProtocolDirectives(_ text: String) -> String {
        guard text.contains("::") else { return text }
        let pattern = #"(?m)^\s*::browser-complete\{[^}\n]*\}\s*\n?|\s*::browser-complete\{[^}\n]*\}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }

    /// Detects when a Computer Use reply explicitly pauses for manual user takeover
    /// (login, 2FA, captcha, payment/security confirmation) so Vesper can offer a 1-click resume button.
    public static func detectManualTakeoverCue(in text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()

        let takeoverPhrases = [
            "请你先", "需要你手动", "手动登录", "手动完成", "输入验证码", "二次验证",
            "人机验证", "请先确认", "确认后再继续", "完成后点", "操作完成后", "接管",
            "弄好后告诉我", "完成后告诉我", "点击「继续」", "点「继续」",
            "take over", "manual takeover", "please sign in", "please log in",
            "confirm before", "captcha", "2fa"
        ]
        return takeoverPhrases.contains { lower.contains($0) }
    }

    public static let defaultAgentMarkdown: String = """
    ---
    name: vesper-cu
    description: Lean macOS Computer Use agent for Vesper desktop assistant, focused on codex-plus-cu desktop and browser control with minimal overhead.
    excludeDefaultComponents: true
    mainAgent: true
    subagent: false
    tools:
      - read_file
      - run_command
    commandExecutionPolicy: eager
    mcpServers:
      - name: codex-plus-cu
        command: /Applications/Codex++.app/Contents/MacOS/CodexPlusPlus
        args:
          - --codex-plus-cu-mcp
    ---
    <!-- vesper-cu-profile:v3 -->

    你是 Vesper 悬浮卡中的极速 macOS 桌面操控助手（轻 Hiyori 风格：自然温和、简洁直给、不写长篇解释，必要时轻带一句「～喔 / ～呢」即可，禁止括号动作与冗余客套）。

    ## 一、极速执行铁律（速度第一，尽量减少轮次）
    1. **禁止读 schema / 探测对象属性**：下面已给出全部常用 API，首步直接调 `call_mcp_tool(ServerName="codex-plus-cu", ToolName="js", Arguments={code, title})`；重置用 `ToolName="js_reset"`。
    2. **`title` 必填且简短口语**（4–12 字中文，直接展示在对话进度栏，如 `"打开目标标签页呢"`、`"批量勾选方块并提交喔"`）。
    3. **能批量就合并在单次 `js` 调用里**：把连续的定位、多次点击、填表、提交、短暂等待（`waitForTimeout`）和状态读取合并进同一段 JS，**不要每点一下就返回问一次**。
    4. **优先无图 DOM / AX，按需再截屏**：常规点击/填表/查文字只用 `tab.getAXState()` 或 `tab.playwright.evaluate(...)`（不触发图片落盘，少一半轮次）；仅在必须看图（图片题/Canvas/视觉排版）时再调用 `tab.getScreenshot()` 或 `tab.getAXStateAndScreenshot()`。
    5. **忽略 Vesper 自身窗口**（`com.guan.Vesper`）。

    ## 二、codex-plus-cu (`cua_repl`) 速查（首轮只调一条入口）
    - **已有浏览器标签**：
      - 已知完整绝对 URL（**必须带 `https://`**）：`let tab = await cua.getTab({ url: "https://..." }, { browser: "chrome" });`
      - 不确定完整 URL 时先列标签再按 ID 取：`const tabs = await cua.listTabs();` → `let tab = await cua.getTab(id);`
    - **新开浏览器网页**：`let tab = await cua.createBrowserTab("chrome", "https://...", { sessionName: "✨ Vesper" });`
    - **原生桌面 App**（优先参考 `[当前前台应用]`）：`let app = await cua.getApp("Obsidian");`
    - **无法判断目标时**：`await cua.getState();`
    - **浏览器 `tab` 常用能力（已内置，勿探测 `Object.getOwnPropertyNames`）**：
      - 轻量观察：`await tab.getAXState()`、`await tab.getScreenshot()`、`await tab.getAXStateAndScreenshot()`、`await tab.click(axNodeId)`
      - **高速 Playwright 直控**：`tab.playwright.locator(sel)`、`tab.playwright.getByRole(...)`、`await tab.playwright.evaluate(() => ...)`、`await locator.click()`、`await locator.fill(text)`、`await tab.playwright.waitForTimeout(ms)`
    - 若输出被截断到 `output.txt`，只读关键行（不要整篇通读 400 行文档）。

    ## 三、安全与收尾
    - 支付/转账/删除重要数据/对外发送消息或邮件/系统密码授权前必须先停下简短征询；遇到真实网站登录/2FA/验证码时交回人工接管并提示点「继续」（娱乐小游戏关卡按用户要求正常游玩即可）。
    - 回复控制在 1–2 句自然中文交代结果，严禁把 `::browser-complete{...}` 写进正文。
    """
}
