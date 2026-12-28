import AppKit
import VesperCore

/// Owns the macOS status bar item, application Edit menu (for LSUIElement copy/paste routing),
/// and menu item state synchronization for companion visibility, wardrobe, and desktop snip pins.
@MainActor
final class StatusBarMenuController: NSObject {
    struct Actions {
        let openCard: () -> Void
        let toggleScreenCanvas: () -> Void
        let snipToPin: () -> Void
        let restoreLastPin: () -> Void
        let closeAllPins: () -> Void
        let dismissAllCards: () -> Void
        let captureOCR: () -> Void
        let toggleAutoScreen: () -> Void
        let toggleCompanion: () -> Void
        let toggleSantaHat: () -> Void
        let selectOutfit: (CompanionOutfit) -> Void
        let openSettings: () -> Void
        let openDebugTuner: () -> Void
        let quit: () -> Void
    }

    private let settingsStore: SettingsStore
    private let actions: Actions

    private var statusItem: NSStatusItem?
    private var restoreLastPinMenuItem: NSMenuItem?
    private var closeAllPinsMenuItem: NSMenuItem?
    private var companionToggleMenuItem: NSMenuItem?
    private var santaHatMenuItem: NSMenuItem?
    private var outfitMenuItems: [CompanionOutfit: NSMenuItem] = [:]

    init(settingsStore: SettingsStore, actions: Actions) {
        self.settingsStore = settingsStore
        self.actions = actions
        super.init()
    }

    func installMenus() {
        setupMainMenu()
        setupStatusItem()
        syncAllStates()
    }

    func syncAllStates() {
        syncCompanionMenuTitle()
        syncSantaHatMenuTitle()
        syncOutfitMenuCheckmarks()
    }

    func syncPinnedSnipsMenuItems(openCount: Int, closedCount: Int) {
        if let restoreItem = restoreLastPinMenuItem {
            restoreItem.isHidden = closedCount == 0
            restoreItem.title = closedCount > 1
                ? "恢复上次关闭的桌面贴图（可恢复 \(closedCount) 张）"
                : "恢复上次关闭的桌面贴图"
        }
        if let closeItem = closeAllPinsMenuItem {
            closeItem.isHidden = openCount == 0
            closeItem.title = "关闭全部桌面贴图（\(openCount) 张）"
        }
    }

    // MARK: - Menu Setup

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
            button.toolTip = "Vesper（⌥A 呼出 · ⌥W 画板 · ⌥P 贴图 · ⌥D 全关）"
        }

        let menu = NSMenu()
        menu.addItem(makeItem("发起新对话", action: #selector(handleOpenCard), key: "a", modifiers: [.option]))
        menu.addItem(makeItem("屏上画板", action: #selector(handleToggleScreenCanvas), key: "w", modifiers: [.option]))
        menu.addItem(makeItem("框选桌面悬浮贴图", action: #selector(handleSnipToPin), key: "p", modifiers: [.option]))

        let restorePinItem = makeItem("恢复上次关闭的桌面贴图", action: #selector(handleRestoreLastPin))
        restorePinItem.isHidden = true
        menu.addItem(restorePinItem)
        self.restoreLastPinMenuItem = restorePinItem

        let closePinsItem = makeItem("关闭全部桌面贴图", action: #selector(handleCloseAllPins))
        closePinsItem.isHidden = true
        menu.addItem(closePinsItem)
        self.closeAllPinsMenuItem = closePinsItem

        menu.addItem(makeItem("关闭全部对话框", action: #selector(handleDismissAllCards), key: "d", modifiers: [.option]))
        menu.addItem(makeItem("截图识别文字", action: #selector(handleCaptureOCR), key: "s", modifiers: [.option]))
        menu.addItem(makeItem("切换自动识屏模式（⌘I）", action: #selector(handleToggleAutoScreen)))

        menu.addItem(.separator())

        let companionItem = makeItem("隐藏桌面伴侣（Hiyori）", action: #selector(handleToggleCompanion))
        menu.addItem(companionItem)
        self.companionToggleMenuItem = companionItem

        let hatItem = makeItem("摘下圣诞帽", action: #selector(handleToggleSantaHat))
        menu.addItem(hatItem)
        self.santaHatMenuItem = hatItem

        let outfitParentItem = NSMenuItem(title: "换装", action: nil, keyEquivalent: "")
        let outfitSubmenu = NSMenu(title: "换装")
        for outfit in CompanionOutfit.allCases {
            let entry = makeItem(outfit.displayName, action: #selector(handleSelectOutfit(_:)))
            entry.representedObject = outfit.rawValue
            outfitSubmenu.addItem(entry)
            outfitMenuItems[outfit] = entry
        }
        outfitParentItem.submenu = outfitSubmenu
        menu.addItem(outfitParentItem)

        menu.addItem(.separator())
        menu.addItem(makeItem("设置…", action: #selector(handleOpenSettings), key: ","))

        #if DEBUG
        menu.addItem(makeItem("调试：玻璃调参器…", action: #selector(handleOpenDebugTuner), key: "d", modifiers: [.option, .shift]))
        #endif

        menu.addItem(.separator())
        menu.addItem(makeItem("退出 Vesper", action: #selector(handleQuit), key: "q"))

        item.menu = menu
        self.statusItem = item
    }

    private func makeItem(
        _ title: String,
        action: Selector,
        key: String = "",
        modifiers: NSEvent.ModifierFlags? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if let modifiers {
            item.keyEquivalentModifierMask = modifiers
        }
        item.target = self
        return item
    }

    private func syncCompanionMenuTitle() {
        companionToggleMenuItem?.title = settingsStore.settings.companionEnabled
            ? "隐藏桌面伴侣（Hiyori）"
            : "显示桌面伴侣（Hiyori）"
    }

    private func syncSantaHatMenuTitle() {
        santaHatMenuItem?.title = settingsStore.settings.companionAccessory == .santaHat
            ? "摘下圣诞帽"
            : "戴上圣诞帽"
    }

    private func syncOutfitMenuCheckmarks() {
        let current = settingsStore.settings.companionOutfit
        for (outfit, item) in outfitMenuItems {
            item.state = (outfit == current) ? .on : .off
        }
    }

    // MARK: - Objective-C Menu Targets

    @objc private func handleOpenCard() { actions.openCard() }
    @objc private func handleToggleScreenCanvas() { actions.toggleScreenCanvas() }
    @objc private func handleSnipToPin() { actions.snipToPin() }
    @objc private func handleRestoreLastPin() { actions.restoreLastPin() }
    @objc private func handleCloseAllPins() { actions.closeAllPins() }
    @objc private func handleDismissAllCards() { actions.dismissAllCards() }
    @objc private func handleCaptureOCR() { actions.captureOCR() }
    @objc private func handleToggleAutoScreen() { actions.toggleAutoScreen() }
    @objc private func handleToggleCompanion() { actions.toggleCompanion() }
    @objc private func handleToggleSantaHat() { actions.toggleSantaHat() }
    @objc private func handleOpenSettings() { actions.openSettings() }
    @objc private func handleQuit() { actions.quit() }

    @objc private func handleSelectOutfit(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let outfit = CompanionOutfit(rawValue: raw) else { return }
        actions.selectOutfit(outfit)
    }

    #if DEBUG
    @objc private func handleOpenDebugTuner() { actions.openDebugTuner() }
    #endif
}
