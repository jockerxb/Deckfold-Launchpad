import AppKit
import DeckfoldCore
import Carbon

public final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let store = Store()
    private lazy var model = AppModel(store: store)
    private lazy var view = LauncherView(model: model)
    private let panel = OverlayPanel()
    private let wallpaper = Wallpaper()
    private var wallpaperWatcher: AppWatcher?
    private var status: NSStatusItem?
    private var hotKey: HotKey!
    private var shown = false
    private var startupNote = false
    private var scanning = false
    private var rescanAgain = false
    private var watcher: AppWatcher?
    private let scanQueue = DispatchQueue(label: "deckfold.scan", qos: .userInitiated)

    public override init() { super.init() }

    public func applicationDidFinishLaunching(_ n: Notification) {
        buildMainMenu()
        // 先接好再载入，否则启动阶段保存失败不会提示。异步弹：出错时可能正在处理拖拽
        model.onError = { [weak self] msg in DispatchQueue.main.async { self?.alert("Deckfold", msg) } }
        loadInitial()
        view.onClose = { [weak self] in self?.hide() }
        view.onOverlayChange = { [weak self] on in self?.cover.setDimmed(on) }
        cover.onClick = { [weak self] in self?.view.clickBlank() }
        view.onLaunch = { [weak self] in self?.launch($0) }
        view.onReveal = { [weak self] app in
            self?.hide()
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
        }
        view.onTrash = { [weak self] app in DispatchQueue.main.async { self?.trash(app) } } // 等菜单收起
        view.moreMenu = { [weak self] in self?.buildMenu() }
        panel.contentView = view
        panel.delegate = self
        hotKey = HotKey(HotKeyConfig.load(from: store.dir)) { [weak self] in self?.toggle() }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(dismiss), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // 从程序坞、Spotlight 等别处打开新装的 App，也去掉小蓝点
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(dismiss), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshWallpaper), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        wallpaper.onUpdate = { [weak self] in self?.applyWallpaper() }
        wallpaper.refresh()
        wallpaperWatcher = AppWatcher([WallpaperSource.storeDir.path]) { [weak self] in self?.wallpaper.refresh() }
        watcher = AppWatcher(Scanner.defaultRoots) { [weak self] in self?.rescan() }
        rescan() // 补上启动扫描到开始监听之间的变化
        NSLog("Deckfold 就绪：%d 个 App，%d 页，快捷键 %@ %@", model.resolved.count, model.layout.pages.count,
              hotKey.config.label, "\(hotKey.state)")
        // 手动打开（点程序坞、访达）时直接呼出；登录时自动启动则安静待在后台
        let event = NSAppleEventManager.shared().currentAppleEvent
        // 登录项（SMAppService）由 launchd 启动，可能不带任何事件；手动打开总会带 oapp 事件
        let atLogin = event == nil || event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        updateStatusItem()
        Trackpad.shared.onGesture = { [weak self] in self?.handle($0) }
        Trackpad.shared.setEnabled(pinchOn)
        corners.onTrigger = { [weak self] in
            guard let self, NSApp.modalWindow == nil, !view.isDragging else { return }
            toggle()
        }
        corners.set(HotCorner.saved)
        let guided = UserDefaults.standard.bool(forKey: Self.guideKey)
        if hotKey.state == .failed, guided { // 还没引导过的，引导里会提示
            startupNote = true
            let msg = L("快捷键 %@ 注册失败，可以在“⋯ → 设置…”里更改。", hotKey.config.label)
            DispatchQueue.main.async { self.alert(L("快捷键不可用"), msg) }
        }
        if !guided { startGuide() }
        if !atLogin && !startupNote { DispatchQueue.main.async { self.show() } }
    }

    private func loadInitial() {
        let installed = Scanner.scan()
        var note: String?
        switch store.load() {
        case .loaded(let l): model.replace(l, installed: installed, markNew: true)
        case .recovered(let l, let msg): note = msg; model.replace(l, installed: installed, markNew: true)
        case .unreadable(let msg): note = msg; model.replace(Layout(), installed: installed)
        case .corrupt(let msg): note = msg; importOrEmpty(installed)
        case .missing: importOrEmpty(installed)
        }
        startupNote = note != nil
        if let note { DispatchQueue.main.async { self.alert(L("布局文件有问题"), note) } }
    }

    private func importOrEmpty(_ installed: [InstalledApp]) {
        do {
            guard let db = LaunchpadImporter.defaultDatabase else { throw LaunchpadImporter.Failure(errorDescription: L("没有找到旧 Launchpad 数据库")) }
            let r = try LaunchpadImporter.load(db, installed: installed)
            model.replace(r.layout, installed: installed)
            NSLog("Deckfold %@", r.report)
        } catch {
            model.replace(Layout(), installed: installed)
            NSLog("Deckfold 未导入旧布局：%@", error.localizedDescription)
        }
    }

    // 再次打开 App 也等于呼出
    /// 点程序坞里的 Deckfold：和旧启动台一样开 / 关切换。
    /// 点程序坞可能先让面板失去焦点而关掉，紧接着才收到 reopen，这种情况不要再打开
    public func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if shown { dismiss() } else if Date().timeIntervalSince(lastHide) > 0.5 { show() }
        return false
    }
    private var lastHide = Date.distantPast

    // MARK: 显示 / 隐藏

    private func toggle() { shown ? dismiss() : show() }

    @objc private func show() {
        guard !shown, NSApp.modalWindow == nil else { return } // 提示框弹着时不盖上去，否则点不动
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        shown = true
        closeSettings = false
        panel.setFrame(screen.frame, display: false)
        cover.place(on: screen)
        cover.setDimmed(view.overlay != nil)
        view.topInset = max(24, screen.safeAreaInsets.top)
        let f = screen.frame, v = screen.visibleFrame
        var insets = NSEdgeInsets(top: 0, left: v.minX - f.minX, bottom: v.minY - f.minY, right: f.maxX - v.maxX)
        // 程序坞在底部且自动隐藏：系统不算它的位置，但滑出来会盖住页码圆点。按滑出来的高度（图标 + 上下边距）照样让位
        let dock = UserDefaults(suiteName: "com.apple.dock")
        let tile = dock?.double(forKey: "tilesize") ?? 0, dockTile = tile > 0 ? tile : 48 // 系统设置里「大小」滑块
        if insets.bottom == 0, dock?.bool(forKey: "autohide") == true, (dock?.string(forKey: "orientation") ?? "bottom") == "bottom" {
            insets.bottom = dockTile + 26
        }
        view.dockInsets = insets
        view.dockTileSize = dockTile
        // 自动隐藏在左右两侧：不让位，贴边才算拖到程序坞
        let side = dock?.string(forKey: "orientation")
        view.hiddenDockEdge = insets.left == 0 && insets.right == 0 && dock?.bool(forKey: "autohide") == true
            ? (side == "left" ? .minX : side == "right" ? .maxX : nil) : nil
        applyWallpaper()
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        panel.alphaValue = 0
        view.layoutSubtreeIfNeeded()
        cover.alphaValue = 0
        cover.orderFront(nil)
        panel.makeKeyAndOrderFront(nil)
        view.prepareToShow()
        view.animate(showing: true)
        fadeCover(showing: true)
        rescan()
    }

    /// 用户关掉启动器：开着的设置也一起关，下次打开直接是图标。
    /// 从设置里去改快捷键、跳到系统设置等走 hide()，回来时设置还在。
    @objc private func dismiss() {
        guard shown else { return }
        closeSettings = view.settings != nil
        hide()
    }
    private var closeSettings = false

    private func hide() {
        guard shown else { return }
        shown = false
        lastHide = Date()
        view.closeMenus()
        fadeCover(showing: false)
        view.animate(showing: false) { [weak self] in
            guard let self, !shown else { return } // 淡出途中又被呼出
            if closeSettings { closeSettings = false; view.endOverlay() }
            view.prepareToShow()
            panel.orderOut(nil)
            cover.orderOut(nil)
            // 从访达等处打开时 Deckfold 会被激活，关闭后要把焦点还给之前的 App
            if NSApp.isActive, NSApp.modalWindow == nil { NSApp.hide(nil) }
        }
    }

    public func windowDidResignKey(_ n: Notification) { dismiss() }

    /// 菜单栏那一条跟着启动器一起淡入淡出，时长和 LauncherView.animate 一致
    private func fadeCover(showing: Bool) {
        NSAnimationContext.runAnimationGroup { c in
            c.duration = showing ? 0.24 : 0.18
            cover.animator().alphaValue = showing ? 1 : 0
        }
    }

    @objc private func appLaunched(_ n: Notification) {
        guard let url = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleURL else { return }
        model.opened(path: url.standardizedFileURL.path)
    }

    private func launch(_ app: InstalledApp) {
        hide()
        model.opened(path: app.path)
        // 点的是 Deckfold 自己：已经在运行，关闭面板即可，不要再弹出来
        if app.bundleID == Bundle.main.bundleIdentifier { return }
        let c = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: c) { [weak self] _, err in
            guard let err else { return }
            DispatchQueue.main.async { self?.alert(L("无法打开“%@”", app.name), err.localizedDescription) }
        }
    }

    @objc private func rescan() {
        guard !scanning else { rescanAgain = true; return } // 扫描途中又有变化，扫完补一次
        scanning = true
        scanQueue.async {
            let apps = Scanner.scan()
            DispatchQueue.main.async { self.deliver(apps) }
        }
    }
    private func deliver(_ apps: [InstalledApp]) {
        if view.isDragging { // 拖到一半不换数据
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.deliver(apps) }
            return
        }
        scanning = false
        let before = model.resolved.count
        model.rescanned(apps)
        if model.resolved.count != before { NSLog("Deckfold 列表更新：%d → %d 个 App", before, model.resolved.count) }
        if rescanAgain { rescanAgain = false; rescan() }
    }

    private func applyWallpaper() {
        guard shown, let s = NSScreen.screens.first(where: { $0.frame == panel.frame }) else { return }
        let img = wallpaper.image(for: s)
        view.setWallpaper(img)
        cover.setWallpaper(img)
    }
    @objc private func refreshWallpaper() { wallpaper.refresh() }

    // MARK: 菜单

    private func buildMenu() -> NSMenu {
        if hotKey.state != .ok { hotKey.register() } // 用户改掉别的 App 的键之后自动恢复
        var a = MainMenu.Actions()
        a.showAll = { [weak self] in
            guard let self else { return }
            let ids = model.showAllHidden()
            show() // 已经打开时不做任何事
            if ids.count == 1 { view.locate(ids[0]) } // 只有一个时直接定位
        }
        a.openSettings = { [weak self] in DispatchQueue.main.async { self?.openSettings() } } // 等菜单收起
        a.quit = { NSApp.terminate(nil) }
        return MainMenu.build(hasRemoved: !model.hiddenApps.isEmpty, a)
    }

    private func openSettings() {
        var a = SettingsView.Actions()
        a.hotKey = { [weak self] in self?.hotKey.config.label ?? "" }
        a.changeHotKey = { [weak self] in DispatchQueue.main.async { self?.changeShortcut() } }
        a.language = { Language.current() }
        a.setLanguage = { l in
            l.save()
            DispatchQueue.main.async { Language.relaunch() }
        }
        a.iconShown = { [weak self] in self?.status != nil }
        a.setIconShown = { [weak self] on in
            UserDefaults.standard.set(on, forKey: Self.menuBarKey)
            self?.updateStatusItem()
        }
        a.startup = startupActions()
        a.hotCorner = { HotCorner.saved }
        a.setHotCorner = { [weak self] c in c.save(); self?.corners.set(c) }
        a.version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        a.checkUpdate = { done in UpdateCheck.run(current: a.version, done: done) }
        a.openPage = { [weak self] url in self?.hide(); NSWorkspace.shared.open(url) }
        a.openGitHub = { [weak self] in self?.hide(); NSWorkspace.shared.open(URL(string: "https://github.com/jockerxb/Deckfold-Launchpad")!) }
        a.done = { [weak self] in self?.view.endOverlay() }
        show()
        view.startOverlay(SettingsView(a))
    }

    private func trash(_ app: InstalledApp) {
        guard NSApp.modalWindow == nil else { return }
        let running = Trash.isRunning(app)
        var text = L("它会留在废纸篓里，清空废纸篓前都可以放回原处。放回后会回到原来的位置。")
        if !BackgroundServices.find(appPath: app.path, bundleID: app.bundleID).isEmpty {
            text += "\n\n" + L("这个 App 装有后台服务，移到废纸篓不会移除它们。建议用它自带的卸载程序。")
        }
        let go = alert(running ? L("“%@”正在运行", app.name) : L("将“%@”移到废纸篓？", app.name), text,
                       buttons: [L("取消"), running ? L("退出并移到废纸篓") : L("移到废纸篓")], destructive: 1, stay: true)
        guard go == 1 else { show(); return }
        // 移完再回启动器：可能要弹保存提示、授权框或密码框，启动器会把它们挡在后面
        guard running else { moveToTrash(app); return }
        Trash.quit(app) { [weak self] ok in
            if ok { self?.moveToTrash(app) } else {
                self?.alert(L("“%@”还没有退出", app.name), L("它可能在等你保存内容。这次没有移到废纸篓。"))
            }
        }
    }

    private func moveToTrash(_ app: InstalledApp) {
        Trash.move(app) { [weak self] r in
            guard let self else { return }
            switch r {
            case .moved: shown ? rescan() : show() // show 也会重新扫描，图标立刻消失
            case .cancelled: show()
            case .notAllowed:
                let open = alert(L("需要你手动移到废纸篓"),
                                 L("“%@”属于管理员，Deckfold 需要通过访达来移动它，但没有获得控制访达的许可。可以在访达里把它拖到废纸篓；也可以到“系统设置 → 隐私与安全性 → 自动化”里允许 Deckfold 控制访达。", app.name),
                                 buttons: [L("在访达中显示"), L("取消")])
                if open == 0 { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)]) }
            case .failed(let why): alert(L("没能移到废纸篓"), why, backToLauncher: true)
            }
        }
    }

    private func changeShortcut() {
        guard NSApp.modalWindow == nil else { return }
        hide()
        hotKey.suspend()
        NSApp.activate(ignoringOtherApps: true)
        let recorder = ShortcutRecorder()
        let new = recorder.run(current: hotKey.config)
        var failure: String?
        if let new {
            do { try new.save(to: store.dir); hotKey.apply(new) } catch { failure = error.localizedDescription }
        }
        hotKey.register() // 取消时恢复原来的
        if let failure { alert(L("快捷键没有保存"), failure) }
        // 从引导、设置里来的回到原处，不能先 hide：它是异步的，会把刚显示的面板又收走
        if let g = view.overlay { g.refresh(); show() } else { NSApp.hide(nil) }
    }

    private static let guideKey = "guideDone"

    private func startGuide() {
        var a = OnboardingView.Actions()
        a.hotKey = { [weak self] in (self?.hotKey.config.label ?? "", self?.hotKey.state == .ok) }
        a.changeHotKey = { [weak self] in DispatchQueue.main.async { self?.changeShortcut() } }
        a.startup = startupActions()
        a.done = { [weak self] in
            UserDefaults.standard.set(true, forKey: Self.guideKey)
            self?.view.endOverlay()
        }
        view.startOverlay(OnboardingView(a))
    }

    /// 欢迎页、设置共用的开关
    private func startupActions() -> StartupActions {
        var a = StartupActions()
        a.loginItem = { LoginItem.isOn }
        a.setLoginItem = { [weak self] on in DispatchQueue.main.async { self?.setLoginItem(on); self?.view.overlay?.refresh() } }
        a.pinch = { [weak self] in Trackpad.shared.isAvailable ? self?.pinchOn : nil }
        a.setPinch = { on in
            UserDefaults.standard.set(on, forKey: Self.pinchKey)
            Trackpad.shared.setEnabled(on)
        }
        a.openTrackpadSettings = { [weak self] in
            self?.hide()
            self?.openTrackpadSettings()
        }
        return a
    }

    /// 登录时打开。被用户在系统设置里关掉过的，要去系统设置里打开。
    private func setLoginItem(_ on: Bool) {
        let back = view.overlay != nil // 从引导、设置里来的，关掉弹窗回到原处
        if let err = LoginItem.set(on) {
            alert(L("没能更改“登录时打开”"), err, backToLauncher: back)
        } else if on, LoginItem.needsApproval {
            let go = alert(L("还需要在系统设置里允许"), L("请在“系统设置 → 通用 → 登录项”里打开 Deckfold。"),
                           buttons: [L("好"), L("打开登录项设置")], backToLauncher: back)
            if go == 1 { hide(); LoginItem.openSettings() }
        }
    }

    private func openTrackpadSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")!)
    }

    private static let pinchKey = "pinchToOpen" // 默认 false
    private var pinchOn: Bool { UserDefaults.standard.bool(forKey: Self.pinchKey) }

    /// 捏合打开，张开关闭。
    private func handle(_ g: PinchRecognizer.Gesture) {
        guard NSApp.modalWindow == nil, !view.isDragging else { return }
        switch g {
        case .pinch: show()
        case .spread: dismiss()
        }
    }

    private static let menuBarKey = "showMenuBarIcon" // 默认 false
    private let corners = HotCornerMonitor()
    private let cover = MenuBarCover()

    private func updateStatusItem() {
        let on = UserDefaults.standard.bool(forKey: Self.menuBarKey)
        if on, status == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            i.button?.image = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "Deckfold")
            let m = NSMenu() // 左键右键都弹菜单，内容在打开前才生成
            m.delegate = self
            i.menu = m
            status = i
        } else if !on, let i = status {
            NSStatusBar.system.removeStatusItem(i)
            status = nil
        }
    }

    public func menuNeedsUpdate(_ m: NSMenu) {
        m.autoenablesItems = false
        m.removeAllItems()
        let built = buildMenu()
        for i in built.items { built.removeItem(i); m.addItem(i) }
    }

    @discardableResult
    /// destructive：那个按钮标红；第一个按钮是默认（回车）。backToLauncher：关掉弹窗后回到启动器。stay：两样都不做，由调用方接着处理。
    private func alert(_ title: String, _ text: String, buttons: [String] = [], destructive: Int? = nil, backToLauncher: Bool = false, stay: Bool = false) -> Int {
        hide()
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title; a.informativeText = text
        for b in buttons { a.addButton(withTitle: b) }
        if let d = destructive, a.buttons.indices.contains(d) { a.buttons[d].hasDestructiveAction = true }
        let r = a.runModal()
        if backToLauncher { show() } else if !stay { NSApp.hide(nil) } // hide 是异步的，不能和 show 连用
        return r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    /// 有编辑菜单，搜索框里 ⌘C/⌘V/⌘A 才有效。
    private func buildMainMenu() {
        let edit = NSMenu(title: L("编辑"))
        edit.addItem(withTitle: L("撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("拷贝"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        for sub in [NSMenu(title: "Deckfold"), edit] { // 不放 ⌘Q、⌘H，避免误退出后快捷键失效
            let i = NSMenuItem(); i.submenu = sub; main.addItem(i)
        }
        NSApp.mainMenu = main
    }
}
