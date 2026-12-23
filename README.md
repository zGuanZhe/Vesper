<div align="center">

<img src="docs/assets/icon.png" width="108" height="108" alt="Vesper icon" />

# Vesper

**暮紫微光、支持原生 Live2D 桌面伴侣与双引擎对话的 macOS Liquid Glass AI 工作台**

*A native macOS 26+ Liquid Glass desktop companion & floating AI workbench — pairing an embedded Live2D partner with instant branching chat, persistent sessions, and dual-engine routing.*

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
  <a href="#桌面伴侣资源配置">桌面伴侣</a> ·
  <a href="#架构与扩展">架构与扩展</a>
</p>

</div>

---

> **`⌥A` 呼出头顶聊天框 / 划词捕获**，**`⌥D` 一键收起全部窗口**，**`⌥S` 区域截图识字**，**`⌘I` 持续自动识屏**。  
> 从左下角静静守候的 Live2D 伴侣、纯紫系通透液态玻璃对话、流式口型与物理跟随，到多窗口并行分支与本地会话续聊——全程原生 Swift 6 轻量运行。

## 核心特性

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>💜 纯紫系液态玻璃与头顶聊天气泡</h3>
      基于 macOS 26+ 原生 <code>NSGlassEffectView(.clear)</code> 与底层 <code>NSVisualEffectView</code> 柔化叠合，统一采用暮紫 / 薰衣草紫视觉体系；支持在桌面伴侣头顶弹出并向上平滑生长，内置 <a href="https://github.com/gonzalezreal/textual">Textual</a> 渲染 Markdown、代码高亮、LaTeX 公式与 <code>&lt;think&gt;</code> 折叠思考条。
    </td>
    <td width="50%" valign="top">
      <h3>✨ 原生内嵌 Live2D 桌面伴侣</h3>
      通过离线 <code>vesper-companion://</code> 协议零端口驱动 Live2D，固定停靠左下角且完全点击穿透；平时鼠标靠近自动渐隐防遮挡、开启对话后常驻可见。30Hz 全局鼠标采样直连 <code>updateFocus</code> 物理前管线，驱动转头、身体微倾、发丝晃动、自然眨眼与流式回复口型，支持实时调节缩放、偏移与头部跟随幅度，以及一键导入 <code>.zip</code> 模型包。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>⚡ 双引擎与翻译纯净隔离</h3>
      一套界面无缝切换 <strong>极速网关（OpenAI 兼容 <code>/v1</code>）</strong> 与 <strong>Antigravity CLI（<code>agy --resume</code>）</strong>：日常翻译自动隔离伴侣人设并直连极速网关、仅输出纯净译文；深度协作可一键切至 Antigravity，自动续聊并支持附带屏幕截图直问。
    </td>
    <td width="50%" valign="top">
      <h3>🗂️ 本地持久化会话与递归分支</h3>
      会话自动原子持久化至 <code>sessions.json</code>（<code>0600</code>），支持关键词搜索、按引擎筛选、置顶防淘汰、一键导出 Markdown、红标删除及 Antigravity 原生 <code>--resume</code> 恢复。回复中划词或按 <strong><code>⌘↵</code></strong> 可并排展开多层分支窗口，自动防重叠挤压排布。
    </td>
  </tr>
</table>

## 快捷键

| 快捷键 | 范围 | 说明 |
| :---: | :---: | :--- |
| `⌥A` | 全局 | 在伴侣头顶固定位置发起新对话并开启划词捕获；空白聚焦时再次按下收起 |
| `⌥D` | 全局 | 一键快速关闭全部打开的主对话与分支对话框 |
| `⌥S` | 全局 | 框选屏幕区域进行本地 Vision OCR（`zh-Hans` + `en-US`），识别卡片同样在伴侣头顶展开 |
| `⌘I` | 卡片 / 可设全局 | 切换**自动识屏模式**：开启后每次发送消息自动隐藏浮卡并附带当前整屏画面 |
| `↵` / `⇧↵` | 卡片 | 当前对话发送 / 换行（完整保护中文输入法 `hasMarkedText()`） |
| `⌘↵` | 卡片 | 在旁边新开分支窗口发送，继承前文且不污染主对话 |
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
- 可选：**Antigravity CLI**（`/opt/homebrew/bin/agy`），用于启用 Antigravity 引擎

### 构建与运行

```bash
# 一键增量编译、安装至 ~/Applications/Vesper.app 并启动
./scripts/dev.sh

# 运行 VesperCore 单元测试
./scripts/test.sh
```

### 首次配置

1. 从菜单栏 `✦` 图标打开 **设置…（`⌘,`）**。
2. 在 **AI 网关** 中选择默认引擎（极速网关 / Antigravity），配置 Base URL 与 API Key（原子写入 `~/Library/Application Support/Vesper/secrets.json`，权限 `0600`），并按需设置视觉模型覆盖。
3. 在 **桌面伴侣** 中调节缩放、向下偏移、头部跟随幅度，或导入自定义 Live2D `.zip` 模型包。
4. 在 **系统权限** 中按需授予 **辅助功能**（跨应用划词）与 **屏幕录制**（自动识屏 / 区域 OCR）。

<details>
<summary><b>推荐：配置本地持久自签名证书（避免重编后重授辅助功能权限）</b></summary>

<br/>

```bash
./scripts/setup_local_cert.sh
```

随后打开 **钥匙串访问 → 登录 → 证书 → `"Vesper Local Dev"` → 信任 → 将「代码签名」设为「始终信任」**。此后运行 `./scripts/dev.sh` 会自动使用该证书签名。

</details>

## 桌面伴侣资源配置

为保持开源仓库纯净（MIT 协议），Live2D 运行时脚本与角色模型资源均存放于仓库外的应用数据目录：

```text
~/Library/Application Support/Vesper/Companion/
├── runtime/
│   ├── live2dcubismcore.min.js   # Live2D Cubism Core 5
│   ├── pixi.min.js               # PixiJS 7
│   └── cubism4.min.js            # pixi-live2d-display (Cubism 4/5)
└── models/
    └── hiyori/                   # 默认模型目录（含 .model3.json 与贴图），亦可在设置内导入 .zip
```

## 架构与扩展

项目分为 `VesperCore`（纯 Swift 6 领域层，无 UI 依赖）与 `Vesper`（macOS 原生应用层）两个 Target：

| 协议 / 模块 | 当前实现 | 职责 |
| :--- | :--- | :--- |
| `AIProviderProtocol` | `OpenAICompatibleProvider` / `AntigravityProvider` | 统一流式对话、思考链分流、视觉路由与 CLI `--resume` |
| `SessionStoreProtocol` | `LocalFileSessionStore` / `InMemorySessionStore` | 原子持久化（`0600`）、置顶保活、检索与 Markdown 导出 |
| `CompanionAnchorLayout` | 纯几何布局与表情线索推断 | 头顶锚点、向上生长约束与回复情绪触发 |
| `ContextSourceProtocol` | `SelectionCaptureService` / `ScreenOCRService` | 跨应用划词、区域 OCR 与发送时自动整屏截取 |
| `SecretStoreProtocol` | `LocalFileSecretStore` | `0600` 本地密钥存储 |

## 依赖致谢

- [OpenSelection](https://github.com/ganeshmshetty/OpenSelection) (`2.16.9` · Apache-2.0) — 跨应用划词读取引擎
- [Textual](https://github.com/gonzalezreal/textual) (`0.5.0+` · MIT) — SwiftUI 原生 Markdown、LaTeX 与跨段落选区渲染
- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (`3.1.0+` · MIT) — 全局快捷键注册与录制

## 开源协议

基于 [MIT License](LICENSE) 开源。
