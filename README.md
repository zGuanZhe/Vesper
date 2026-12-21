# Glint

A lightweight, native **macOS 26+ Liquid Glass** floating AI assistant focused on two shortcuts: **`⌥A`** (new chat & live cross-app selection capture) and **`⌥S`** (screenshot OCR).

Built with Swift 6 (`STRICT_CONCURRENCY: complete`), AppKit (`NSPanel` + `NSGlassEffectView`), SwiftUI (`GlassEffectContainer`), Apple Vision, `OpenSelection`, `Textual`, and `KeyboardShortcuts`.

## Highlights

- **Smoked Clear Liquid Glass**: Combines behind-window `NSVisualEffectView` softening with native macOS 26+ `NSGlassEffectView(.clear)` optics, concentric radii, and semantic translucent button tints.
- **Two Shortcuts, One Unified Card**:
  - `⌥A`: Opens a fresh chat (previous session preserved via `↶` / `⌘Z`). While open, dragging text in any other app automatically attaches it to the card.
  - `⌥S`: Region screenshot (`screencapture -i -x`) → on-device Vision OCR (`RecognizeTextRequest`, explicit `zh-Hans` + `en-US`) → same unified card with copy, translate, explain, and follow-up.
- **Recursive Multi-Window Branching**:
  - Two send buttons: **`↑`** (`↵`) continues in the current conversation; **`⎇`** (`⌘↵`) spawns a parallel branch window alongside it, inheriting parent context without polluting the parent thread.
  - Selecting text inside any reply pops up a quote bar where **Translate** and **Explain** branch by default (with a **`↓`** fallback button to continue in-place).
  - `RibbonLayoutSolver` keeps multiple branches side-by-side with zero overlap, shifting the group inside screen bounds and smoothly squeezing widths when space tightens.
- **Rich Markdown, Math & Reasoning**: Powered by `Textual` (cross-paragraph native selection, code highlighting, LaTeX math), with streaming coalescing and collapsible reasoning (`reasoning_content` & inline `<think>` blocks).
- **Chinese IME Friendly**: Custom `NSTextView` composer guards `hasMarkedText()` so `Enter` and `Esc` never submit or clear active candidate composition.
- **OpenAI-Compatible Gateway Support**: Works with any OpenAI-compatible `/v1` endpoint (defaults to `http://127.0.0.1:3000/v1`), with one-click `/models` fetching, vision model override slot, and `0600` local file secret storage (`~/Library/Application Support/Glint/secrets.json`).

## Shortcuts

| Shortcut | Scope | Action |
|---|---|---|
| `⌥A` | Global | Start new conversation / live selection capture (dismiss if already empty & focused) |
| `⌥S` | Global | Capture screen region for OCR |
| `↵` / `⇧↵` | Card | Send in current conversation / newline |
| `⌘↵` | Card | Send in a new side-by-side branch window |
| `⌘N` / `⌘Z` | Card | New conversation / restore previous session |
| `⌘P` / `⌘⇧C` | Card | Toggle pin level / copy context or latest reply |
| `Esc` | Card | Cancel stream → clear composer → clear quote → dismiss |
| `⌥⇧D` | Debug build | Toggle live Liquid Glass tuner & mock state preview |

## Requirements

- macOS 26.0+ (Apple Silicon recommended)
- Xcode 26+ (Swift 6)
- [XcodeGen](https://github.com/yonaskolberg/xcodegen) (`brew install xcodegen`)

## Build & Run

```bash
# Optional one-time local code-signing cert so Accessibility permission persists across rebuilds
./scripts/setup_local_cert.sh
# Then open Keychain Access -> login -> Certificates -> "Glint Local Dev" -> Trust -> Code Signing: Always Trust

# Build, install to ~/Applications/Glint.app, and launch
./scripts/dev.sh

# Run Core unit tests
./scripts/test.sh
```

`scripts/dev.sh` only re-runs `xcodegen` when `project.yml` or the source file list changes, and removes the intermediate `build/.../Glint.app` copy after installing to avoid Spotlight duplicates.

## Architecture & Extension Seams

`Glint` is split into two targets (`GlintCore` + `Glint`) with five protocol seams:

- `AIProviderProtocol`: Streaming events (`reasoningDelta`, `contentDelta`, `usage`, `finished`), multimodal `ContentPart.image`, and model listing.
- `ContextSourceProtocol`: Unified `CapturedContext` pipeline for `.selection`, `.screenOCR`, and future sources (clipboard, direct VLM screenshots, browser page).
- `CardActionProtocol` & `ActionRegistry`: Built-in Translate / Explain / Copy actions and pluggable custom prompt actions.
- `SessionStoreProtocol`: Defaults to `InMemorySessionStore`; swappable for persistent storage or Markdown/note export.
- `SecretStoreProtocol`: Defaults to atomic `0600` JSON file storage to avoid Keychain ACL prompts during local builds.

## Dependencies

- [OpenSelection](https://github.com/ganeshmshetty/OpenSelection) (`2.16.9`, Apache-2.0)
- [Textual](https://github.com/gonzalezreal/textual) (`0.5.0+`, MIT)
- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (`3.1.0+`, MIT)

## License

MIT — see [LICENSE](LICENSE).
