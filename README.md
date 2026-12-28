<div align="center">

<img src="docs/assets/icon.png" width="108" height="108" alt="Vesper icon" />

# Vesper

**暮紫微光、集成原生 Live2D 桌面伴侣、屏上画板贴图与双引擎 Computer Use 的 macOS Liquid Glass AI 工作台**

*A native macOS 26+ Liquid Glass desktop companion & floating AI workbench — pairing an embedded Live2D partner with an ephemeral screen canvas, floating desktop snip pins, branching chat, and dual-engine Computer Use.*

<p>
  <img src="https://img.shields.io/badge/macOS-26.0%2B-9B6EFF?style=flat-square&logo=apple&logoColor=white" alt="macOS 26+" />
  <img src="https://img.shields.io/badge/Swift-6.0%20Strict-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/UI-Liquid%20Glass-7C69EF?style=flat-square&logo=apple&logoColor=white" alt="Liquid Glass" />
  <img src="https://img.shields.io/badge/License-MIT-2EC4A9?style=flat-square" alt="MIT License" />
</p>

<p>
  <a href="#核心特性">核心特性</a> ·
  <a href="#快捷键">快捷键</a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="#桌面伴侣资源配置">外部资源布局</a> ·
  <a href="#架构与扩展">架构与扩展</a>
</p>

</div>

---

> **`⌥A` 呼出头顶聊天框 / 先选直取**，**`⌥W` 开启屏上画板**，**`⌥P` 框选桌面悬浮贴图**，**`⌥D` 一键全关**，**`⌥S` 区域截图识字**，**`⌘I` 持续自动识屏**。  
> 从左下角静静守候的 Live2D 伴侣、晶透烟紫液态玻璃两段式流水展开、跨软件触控板免按压画板与悬浮贴图，到热预热的 Antigravity Computer Use 与内嵌实时小窗——全程原生 Swift 6 轻量运行。

## 核心特性

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>💜 晶透液态玻璃与流水动效</h3>
      基于 macOS 26+ 原生 <code>NSGlassEffectView(.clear)</code> 烟紫折射材质，失焦锁定活体折射不发浑，配以 <code>OuterFocusRimView</code> 精准聚焦提亮与先向上、再向右的 VSync 两段式流水展开（收起严格反向）。内置 <a href="https://github.com/gonzalezreal/textual">Textual</a> + <a href="https://github.com/gonzalezreal/swiftui-math">SwiftUIMath</a> 原生渲染 Markdown、代码高亮、行内/块级 LaTeX 与 <code>&lt;think&gt;</code> 折叠思考条，长回复停留阅读不强行拉底。
    </td>
    <td width="50%" valign="top">
      <h3>✨ 原生内嵌 Live2D 伴侣与律动换装</h3>
      离线 <code>vesper-companion://</code> 协议零端口驱动 Live2D，左下角穿透停靠、30Hz 鼠标物理跟随，支持可摘戴圣诞帽与六套独立款式无重载热换衣橱；集成 <code>AudioHardwareCreateProcessTap</code> 精准采集 EchoMusic 音频驱动 3-Band 节拍检测与四小节全身律动编舞，支持流式分句 TTS 真口型、端侧语音听写、轻语气泡与 Antigravity Hook 提醒。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>✏️ 屏上画板（<code>⌥W</code>）与桌面悬浮贴图（<code>⌥P</code>）</h3>
      跨应用全屏透明草稿层：基于公开 AppKit <code>NSTouch</code>（<code>.indirect</code>）实现免按压单指双轻点拖画与按住空格连写，与多指手势工具零冲突；支持双指竖直滚动自动穿透并带动笔迹同滚、取消选中工具自由切窗、<code>⌘S</code> 无损保存涂鸦截图及 <code>↩</code> 圈画直问。<code>⌥P</code> 可将任意区域底图与笔迹切出为置顶悬浮贴图，支持拖拽、滚轮缩放与 <code>⌥⇧P</code> 15 张历史召回。
    </td>
    <td width="50%" valign="top">
      <h3>⚡ 双引擎与热预热 AGY Computer Use</h3>
      左上角 <code>[ ⚡极速 | ✨AGY ]</code> 一键秒切：极速网关支持 OpenAI 兼容 <code>/v1</code>、纯净翻译隔离、默认不落盘与 MoonDigest 本地视频总结；AGY 模式通过常驻 <code>--input-format stream-json</code> 热进程池与自动托管的轻量 <code>vesper-cu</code> Agent（挂载 <code>codex-plus-cu</code>，默认 <code>Gemini Helium (Low)</code> 并支持自由切换模型）直接执行桌面与浏览器操作，在极速模式输入 <code>/do &lt;任务&gt;</code> 亦可直达，并在对话卡内嵌实时 PiP 操作画面、折叠步骤流与一键人工接管继续。
    </td>
  </tr>
</table>

## 快捷键

| 快捷键 | 范围 | 说明 |
| :---: | :---: | :--- |
| `⌥A` | 全局 | 在伴侣头顶展开聊天卡并直接捕获当前选中文本；空白聚焦时再次按下收起 |
| `⌥W` | 全局 | 开关跨应用透明屏上画板（`1` 画笔 / `E` 整笔橡皮 / `P` 框选贴图 / `⌘S` 保存涂鸦截图 / `↩` 带图提问） |
| `⌥P` | 全局 | 直接框选屏幕区域切出置顶桌面悬浮贴图（支持拖拽、滚轮缩放、双击关闭） |
| `⌥⇧P` | 全局 | 按关闭顺序召回最近关闭的桌面悬浮贴图（最多 15 张） |
| `⌥D` | 全局 | 一键收起全部对话卡与屏上画板，并立即中止正在进行的 Computer Use 任务 |
| `⌥S` | 全局 | 框选屏幕区域进行本地 Vision OCR（`zh-Hans` + `en-US`） |
| `⌘I` | 卡片 / 可设全局 | 切换**自动识屏模式**：开启后发送消息自动隐藏浮卡并附带当前整屏画面 |
| `↵` / `⇧↵` | 卡片 | 当前对话发送 / 换行（完整保护中文输入法 `hasMarkedText()`） |
| `⌘↵` | 卡片 | 在旁边新开并排分支窗口发送，继承前文且不污染主对话 |
| `⌘N` / `⌘Z` | 卡片 | 开启新对话 / 恢复上一轮会话 |
| `⌘P` | 卡片 | 切换置顶层级（`.floating` ↔ `.statusBar`） |
| `⌘⇧C` | 卡片 | 复制当前上下文原文或最新回复 |
| `Esc` | 卡片 | 逐级退回：停止生成 → 清空输入 → 取消引用 → 关闭当前窗口 |
| `⌥⇧D` | Debug | 打开实时玻璃调参器与 Mock 状态预览（仅 Debug 构建） |

## 快速开始

### 环境要求

- **macOS 26.0+**（推荐 Apple Silicon）
- **Xcode 26+**（Swift 6 Strict Concurrency）
- **[XcodeGen](https://github.com/yonaskolberg/xcodegen)**：`brew install xcodegen`
- 可选：**Antigravity CLI**（`/opt/homebrew/bin/agy`），用于启用 AGY 对话与轻量 Computer Use（`codex-plus-cu` MCP）

### 构建与运行

```bash
# 一键增量编译、签名安装至 ~/Applications/Vesper.app 并启动
./scripts/dev.sh

# 运行 VesperCoreTests + ScreenCanvasCoreTests 单元测试
./scripts/test.sh

# 清理本地 build/ 构建产物
./scripts/clean.sh
```

### 首次配置

1. 从菜单栏 `✦` 图标打开 **设置…（`⌘,`）**。
2. 在 **AI 网关** 中选择默认引擎（极速网关 / AGY），配置 Base URL 与 API Key（原子写入 `~/Library/Application Support/Vesper/secrets.json`，权限 `0600`），并按需选择 AGY Computer Use 模型（默认 `Gemini Helium (Low)`）。
3. 在 **桌面伴侣** 中调节缩放、偏移、头部跟随、配饰/衣橱、听歌律动与语音播报，或导入自定义 Live2D `.zip` 模型包。
4. 在 **系统权限** 中按需授予 **辅助功能**（跨应用划词）、**屏幕录制**（自动识屏 / 区域 OCR / 贴图 / 原生应用预览）与 **麦克风 / 语音识别**（端侧语音输入）。
5. 开机自启通过 `~/Library/LaunchAgents/com.guan.vesper.plist` 托管，可在设置中一键开关。

<details>
<summary><b>推荐：配置本地持久自签名证书（避免重编后重授辅助功能权限）</b></summary>

<br/>

```bash
./scripts/setup_local_cert.sh
```

随后打开 **钥匙串访问 → 登录 → 证书 → `"Vesper Local Dev"` → 信任 → 将「代码签名」设为「始终信任」**。此后运行 `./scripts/dev.sh` 会自动使用该证书签名。

</details>

## 桌面伴侣资源配置

为保持开源仓库纯净（MIT 协议），Live2D 运行时脚本、角色模型、衣橱/配饰贴图与本地视频桥接工具均存放于仓库外的应用数据目录：

```text
~/Library/Application Support/Vesper/
├── Companion/
│   ├── runtime/                  # live2dcubismcore.min.js / pixi.min.js / cubism4.min.js
│   ├── models/hiyori/            # 默认 Live2D 模型（.model3.json 与贴图），亦可在设置导入 .zip
│   ├── accessories/              # 头顶配饰贴图（如 santa_hat.png）
│   └── outfits/                  # 各套热换衣橱 UV 补丁（shirt.png / sleeve.png / meta.json）
└── Tools/
    └── moondigest-mcp/           # 本地 MoonDigest WS Hub（可选，用于浏览器视频字幕总结）
```

> AGY Computer Use 轻量 Profile 会在首次启用时自动写入 `~/.gemini/config/agents/vesper-cu/agent.md`。

## 架构与扩展

项目分为 `VesperCore`（纯 Swift 6 领域层，无 UI 依赖）与 `Vesper`（macOS 原生应用层）两个 Target：

| 协议 / 模块 | 当前实现 | 职责 |
| :--- | :--- | :--- |
| `AIProviderProtocol` | `OpenAICompatibleProvider` / `AntigravityProvider` + `AntigravityWarmSessionPool` | 统一流式对话、思考链与工具步骤分流、常驻热进程池与 `vesper-cu` Computer Use |
| `ComposerSendRouter` | 纯函数路由（`VesperCore`）+ `CardEvents` 强类型通道 | 统一调度 `/do` 操控、视频链接/时间戳查帧、自动识屏与跨层窗口事件 |
| `AntigravityComputerUseProfile` | 自动托管 Profile 与环境自检 | 安装/升级轻量 `vesper-cu` Agent、清理控制标记与检测人工接管提示 |
| `ComputerUseLivePreviewMonitor` | `DispatchSource` + `ScreenCaptureKit` | 实时接入 `codex-plus-cu` PiP 画面、`activity.json` 与原生应用预览回退 |
| `ScreenCanvas` & `PinnedSnip` | `ScreenCanvasDocument` / `TrackpadInkStateMachine` / `PinnedSnipPanel` + `PinnedSnipManager` | 跨软件触控板涂鸦状态机、跟滚几何变换、导出截图与置顶贴图管理 |
| `MarkdownMathParser` | `MarkdownMathParser` + `MarkdownMathView` | 分离 Markdown 与行内/块级 LaTeX，通过 `Textual` + `SwiftUIMath` 原生渲染 |
| `MusicBeatDetector` & `MusicRhythmService` | 进程级 Process Tap + `MusicProcessTapDSP` | 隔离采集 EchoMusic 音频并驱动 60fps 锁相四小节全身编舞 |
| `SessionStoreProtocol` | `LocalFileSessionStore` / `InMemorySessionStore` | 原子持久化（`0600`）、置顶保活、检索与 Markdown 导出 |
| `SelectionCaptureService` & `ScreenOCRService` | 划词引擎 + 统一 `screencapture` / Vision OCR | 跨应用划词、区域 OCR、贴图截屏与发送时自动整屏截取 |

## 依赖致谢

- [OpenSelection](https://github.com/ganeshmshetty/OpenSelection) (`2.16.9` · Apache-2.0) — 跨应用划词读取引擎
- [Textual](https://github.com/gonzalezreal/textual) (`0.5.0+` · MIT) — SwiftUI 原生 Markdown 与跨段落选区渲染
- [SwiftUIMath](https://github.com/gonzalezreal/swiftui-math) (`0.1.0+` · MIT) — SwiftUI 原生 LaTeX 数学排版引擎
- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (`3.1.0+` · MIT) — 全局快捷键注册与录制

## 开源协议

基于 [MIT License](LICENSE) 开源。
