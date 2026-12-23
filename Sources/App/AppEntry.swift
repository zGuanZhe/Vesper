import AppKit
import SwiftUI
import VesperCore

@main
struct VesperApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settingsStore = SettingsStore.shared
    private let workspace = CardWorkspaceManager()
    private let companion = CompanionPetController()
    private let hotkeys = HotkeyController()
    private var statusItem: NSStatusItem?
    private var companionToggleMenuItem: NSMenuItem?
    private var settingsWindow: NSWindow?
    #if DEBUG
    private var debugTuner: DebugGlassTunerController?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        workspace.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        workspace.companionHeadAnchorProvider = { [weak self] in
            self?.companion.headAnchorFrame
        }
        workspace.onCompanionStreamingChanged = { [weak self] streaming in
            self?.companion.setStreaming(streaming)
        }
        workspace.onCompanionSpeechDelta = { [weak self] delta in
            self?.companion.handleAssistantDelta(delta)
        }
        workspace.onCompanionMood = { [weak self] mood in
            self?.companion.triggerMood(mood)
        }
        workspace.onCompanionNudge = { [weak self] kind in
            self?.companion.nudge(kind)
        }
        workspace.onCardVisibilityChanged = { [weak self] isOpen in
            self?.companion.setChatVisible(isOpen)
        }

        companion.onCompanionMoved = { [weak self] headFrame in
            self?.workspace.companionDidMove(to: headFrame)
        }

        #if DEBUG
        let tuner = DebugGlassTunerController { [weak self] mockState in
            self?.workspace.applyMockState(mockState)
        }
        self.debugTuner = tuner
        #endif

        setupStatusItem()

        hotkeys.onOpenVesper = { [weak self] in
            self?.workspace.togglePrimaryFromHotkey()
        }
        hotkeys.onDismissAllCards = { [weak self] in
            self?.workspace.dismissAllCards()
        }
        hotkeys.onCaptureOCR = { [weak self] in
            self?.workspace.triggerOCRCapture()
        }
        hotkeys.onCaptureFullScreen = { [weak self] in
            self?.workspace.triggerFullScreenCapture()
        }
        #if DEBUG
        hotkeys.onToggleDebugTuner = { [weak self] in
            self?.debugTuner?.toggle()
        }
        #endif
        hotkeys.register()

        companion.syncWithSettings()
        syncCompanionMenuTitle()
        ScreenOCRService.shared.warmUpIfStale()
    }

    private func setupMainMenu() {
        // Accessory (LSUIElement) apps still need a mainMenu with Edit commands
        // so Cmd+C / Cmd+V / Cmd+X / Cmd+A / Cmd+Z route into TextField, SecureField, and NSTextView.
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "设置…", action: #selector(handleOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 Vesper", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Vesper")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Vesper（⌥A 呼出 · ⌥D 全关 · ⌥S 识字）"
        }

        let menu = NSMenu()
        let openItem = NSMenuItem(title: "发起新对话", action: #selector(handleOpenCard), keyEquivalent: "a")
        openItem.keyEquivalentModifierMask = [.option]
        openItem.target = self
        menu.addItem(openItem)

        let dismissAllItem = NSMenuItem(title: "关闭全部对话框", action: #selector(handleDismissAllCards), keyEquivalent: "d")
        dismissAllItem.keyEquivalentModifierMask = [.option]
        dismissAllItem.target = self
        menu.addItem(dismissAllItem)

        let ocrItem = NSMenuItem(title: "截图识别文字", action: #selector(handleCaptureOCR), keyEquivalent: "s")
        ocrItem.keyEquivalentModifierMask = [.option]
        ocrItem.target = self
        menu.addItem(ocrItem)

        let fullScreenItem = NSMenuItem(title: "切换自动识屏模式（⌘I）", action: #selector(handleCaptureFullScreen), keyEquivalent: "")
        fullScreenItem.target = self
        menu.addItem(fullScreenItem)

        menu.addItem(.separator())

        let companionItem = NSMenuItem(title: "隐藏桌面伴侣（Hiyori）", action: #selector(handleToggleCompanion), keyEquivalent: "")
        companionItem.target = self
        menu.addItem(companionItem)
        self.companionToggleMenuItem = companionItem

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(handleOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        #if DEBUG
        let tunerItem = NSMenuItem(title: "调试：玻璃调参器…", action: #selector(handleOpenDebugTuner), keyEquivalent: "d")
        tunerItem.keyEquivalentModifierMask = [.option, .shift]
        tunerItem.target = self
        menu.addItem(tunerItem)
        #endif

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 Vesper", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    @objc private func handleOpenCard() {
        workspace.togglePrimaryFromHotkey()
    }

    @objc private func handleDismissAllCards() {
        workspace.dismissAllCards()
    }

    @objc private func handleCaptureOCR() {
        workspace.triggerOCRCapture()
    }

    @objc private func handleCaptureFullScreen() {
        workspace.triggerFullScreenCapture()
    }

    @objc private func handleOpenSettings() {
        openSettingsWindow()
    }

    @objc private func handleToggleCompanion() {
        companion.toggleVisibility()
        syncCompanionMenuTitle()
    }

    private func syncCompanionMenuTitle() {
        companionToggleMenuItem?.title = settingsStore.settings.companionEnabled
            ? "隐藏桌面伴侣（Hiyori）"
            : "显示桌面伴侣（Hiyori）"
    }

    #if DEBUG
    @objc private func handleOpenDebugTuner() {
        debugTuner?.toggle()
    }
    #endif

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }

    private func openSettingsWindow() {
        if let window = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = SettingsView(
            settingsStore: settingsStore,
            companion: companion,
            onAppearanceChange: { [weak self] mode in
                self?.workspace.updateAppearance(mode)
            },
            onCompanionVisibilityChange: { [weak self] in
                self?.companion.syncWithSettings()
                self?.syncCompanionMenuTitle()
            }
        )
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Vesper 设置"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.center()
        window.isReleasedWhenClosed = false
        self.settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
