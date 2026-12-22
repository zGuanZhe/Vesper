<div align="center">

<img src="docs/assets/icon.png" width="108" height="108" alt="Glint icon" />

# Glint

**清透、轻盈、支持并行分支对话的 macOS 原生 Liquid Glass AI 悬浮助手**

*A lightweight, native macOS 26+ Liquid Glass floating AI assistant — built around just two shortcuts.*

<p>
  <img src="https://img.shields.io/badge/macOS-26.0%2B-0A84FF?style=flat-square&logo=apple&logoColor=white" alt="macOS 26+" />
  <img src="https://img.shields.io/badge/Swift-6.0%20Strict-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/UI-Liquid%20Glass-7C69EF?style=flat-square" alt="Liquid Glass" />
  <img src="https://img.shields.io/badge/License-MIT-2EC4A9?style=flat-square" alt="MIT License" />
</p>

<p>
  <a href="#核心特性">核心特性</a> ·
  <a href="#交互流程">交互流程</a> ·
  <a href="#快捷键">快捷键</a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="#架构与扩展">架构与扩展</a>
</p>

</div>

---

> 只保留最顺手的两个入口：**`⌥A` 新对话 / 跨应用划词捕获**，**`⌥S` 截图识别文字**。  
> 从待命、附着上下文、流式回答，到并排展开多层分支追问——全程保持克制的通透感与流畅动效。

## 核心特性

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>💎 清透烟熏液态玻璃</h3>
      基于 macOS 26+ 原生 <code>NSGlassEffectView(.clear)</code> 与底层 <code>NSVisualEffectView</code> 柔化叠合，兼顾通透折射与深/浅壁纸上的阅读对比度；同心圆角、柔和语义配色（海天蓝发送 / 淡紫分支 / 薄荷青复制），自动适配「减少透明度」与「减少动态效果」。
    </td>
    <td width="50%" valign="top">
      <h3>⎇ 多窗口并排递归分支</h3>
      输入栏配备双发送键：<strong><code>↑</code>（↵）</strong>在当前对话继续追问，<strong><code>⎇</code>（⌘↵）</strong>在旁边新开分支窗口并继承前文。在回复中划词后，<strong>翻译 / 解释默认直接开分支</strong>，原对话零污染，支持无限递归与零重叠流畅挤压排布。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>⚡️ 两个快捷键统一体验</h3>
      <strong><code>⌥A</code></strong> 发起新对话（上一轮自动暂存，<code>⌘Z</code> 可秒恢复），浮卡打开期间去任何应用划词都会自动附着；<strong><code>⌥S</code></strong> 调用系统框选 + 端侧 Vision（显式 <code>zh-Hans</code> + <code>en-US</code>）在<strong>同一张卡片</strong>里完成识别、复制、翻译、解释与追问。
    </td>
    <td width="50%" valign="top">
      <h3>✍️ 顺滑阅读与中文输入</h3>
      内置 <a href="https://github.com/gonzalezreal/textual">Textual</a> 渲染 Markdown、代码高亮、LaTeX 公式与跨段落划词；自动分流 <code>reasoning_content</code> 与 <code>&lt;think&gt;</code> 折叠思考条。自定义 <code>NSTextView</code> 精确保护 <code>hasMarkedText()</code>，中文输入法组词回车与 <code>Esc</code> 绝不误触发。
    </td>
  </tr>
</table>

## 交互流程

```mermaid
flowchart LR
    A["⌥A 发起新对话"] --> B["直接提问 或<br/>跨应用划词自动附着"]
    S["⌥S 区域截图"] --> O["Vision 端侧 OCR<br/>保留原文与原图"]
    O --> B
    B --> C["原地流式回复<br/>Markdown · 公式 · 思考链"]
    C -->|"↵ / ↑"| C
    C -->|"划词点翻译 / 解释<br/>或 ⌘↵ / ⎇"| D["并排新开分支窗口<br/>继承前文 · 零重叠挤压"]
    D -->|"继续划词或 ⌘↵"| E["分支 2 / 分支 N"]
```

### 多窗口自动挤压排布

```text
单窗待命        [  Glint  ]                             344pt
主窗对话        [      Glint      ]                     392pt
开 1 个分支     [      Glint      ] [   分支   ]         392 + 356pt（顶边对齐，零重叠）
屏幕空间吃紧    [   Glint   ][  分支  ][ 分支 2 ][ 分支 3 ]  等比平滑挤压（最小 296pt），关窗自动舒展
```

## 快捷键

| 快捷键 | 范围 | 说明 |
| :---: | :---: | :--- |
| `⌥A` | 全局 | 发起新对话并开启实时划词捕获（当前为空白且聚焦时收起） |
| `⌥S` | 全局 | 框选屏幕区域进行本地 OCR 识别 |
| `↵` / `⇧↵` | 卡片 | 当前对话发送 / 换行（中文组词期自动放行） |
| `⌘↵` | 卡片 | 在旁边新开分支窗口发送（有划词引用且未输入时直接分支解释） |
| `⌘N` / `⌘Z` | 卡片 | 开启新对话 / 恢复上一轮会话 |
| `⌘P` | 卡片 | 切换置顶层级（`.floating` ↔ `.statusBar`） |
| `⌘I` | 卡片 | 附加当前整个屏幕截图（自动压缩至长边 1600px JPEG，支持一键识字与视觉模型路由） |
| `⌘⇧C` | 卡片 | 复制当前上下文原文或最新回复 |
| `Esc` | 卡片 | 逐级退回：停止生成 → 清空输入 → 取消引用 → 关闭窗口 |
| `⌥⇧D` | Debug | 打开实时玻璃调参器与 Mock 状态预览（仅 Debug 构建） |

## 快速开始

### 环境要求

- **macOS 26.0+**（推荐 Apple Silicon）
- **Xcode 26+**（Swift 6）
- **[XcodeGen](https://github.com/yonaskolberg/xcodegen)**：`brew install xcodegen`

### 构建与运行

```bash
git clone https://github.com/zGuanZhe/Glint.git
cd Glint

# 一键编译、安装至 ~/Applications/Glint.app 并启动
./scripts/dev.sh

# 运行 GlintCore 单元测试
./scripts/test.sh
```

### 首次配置

1. 从菜单栏 `✦` 图标打开 **设置…（`⌘,`）**。
2. 填入兼容 OpenAI `/v1` 协议的 **Base URL**（默认 `http://127.0.0.1:3000/v1`）与 **API Key**（支持 `⌘V` 或一键粘贴，原子写入 `~/Library/Application Support/Glint/secrets.json`，权限 `0600`）。
3. 点击 **「拉取模型」** 测试连通性并选择默认模型。
4. 在「系统权限」中授予 **辅助功能** 权限以启用跨应用划词捕获。

<details>
<summary><b>推荐：配置本地持久自签名证书（避免每次重编重开权限）</b></summary>

<br/>

默认构建使用 ad-hoc 签名，每次重新编译会改变 `cdhash` 导致辅助功能权限失效。只需执行一次：

```bash
./scripts/setup_local_cert.sh
```

随后打开 **钥匙串访问 → 登录 → 证书 → `"Glint Local Dev"` → 信任 → 将「代码签名」设为「始终信任」**。此后运行 `./scripts/dev.sh` 会自动使用该证书签名，权限永久保留。

</details>

<details>
<summary><b>开发者体验与构建脚本细节</b></summary>

<br/>

- `scripts/dev.sh` 通过哈希指纹仅在 `project.yml` 或源文件列表变化时才重跑 `xcodegen`，日常纯改 UI/逻辑直接增量编译。
- 安装到 `~/Applications/Glint.app` 后会自动清理 `build/.../Glint.app` 产物并添加 `.metadata_never_index`，避免 Spotlight 出现两个同名应用。
- `scripts/clean.sh` 可一键清理 `build/` 缓存目录。

</details>

## 架构与扩展

项目分为 `GlintCore`（纯 Swift 6 领域层，无 UI 依赖）与 `Glint`（macOS 原生应用层）两个 Target，并预留了 5 个清晰协议边界，方便按需演进：

| 扩展接口 | 当前默认实现 | 后续可直接接入 |
| :--- | :--- | :--- |
| `AIProviderProtocol` | `OpenAICompatibleProvider`（SSE + 思考分流） | Anthropic 原生、Apple Intelligence、本地 MLX、原图直问 VLM |
| `ContextSourceProtocol` | `SelectionCaptureService`（`OpenSelection`） | 剪贴板图片/文本、全屏截图直问、浏览器当前页上下文 |
| `CardActionProtocol` | `Translate` / `Explain` / `Copy` | 自定义 Prompt 快捷指令、代码审查、一键归档到 Obsidian |
| `SessionStoreProtocol` | `InMemorySessionStore`（内存防误关恢复） | SQLite 历史检索、收藏夹、Markdown 导出 |
| `SecretStoreProtocol` | `LocalFileSecretStore`（`0600` 本地文件） | macOS Keychain |

## 依赖致谢

- [OpenSelection](https://github.com/ganeshmshetty/OpenSelection) (`2.16.9` · Apache-2.0) — 跨应用五级策略划词读取引擎
- [Textual](https://github.com/gonzalezreal/textual) (`0.5.0+` · MIT) — SwiftUI 原生 Markdown、LaTeX 与跨段落选区渲染
- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (`3.1.0+` · MIT) — 全局快捷键注册与录制

## 开源协议

基于 [MIT License](LICENSE) 开源。
