import AppKit
import DeckfoldCore
import DeckfoldUI

/// 用合成事件驱动真实的 LauncherView（不显示窗口、不碰用户数据）。
func uiChecks() {
    _ = NSApplication.shared
    let apps = (0..<80).map { i -> InstalledApp in
        let n = String(format: "A%02d", i)
        return InstalledApp(path: "/Applications/\(n).app", bundleID: "t." + n, name: n, category: i == 6 ? "public.app-category.utilities" : nil)
    }
    let model = AppModel(installed: apps)
    let v = LauncherView(model: model)
    let w = OverlayPanel()
    w.setFrame(NSRect(x: 0, y: 0, width: 1512, height: 982), display: false)
    w.contentView = v
    v.layoutSubtreeIfNeeded()
    var launched: [String] = [], closed = 0
    v.onLaunch = { launched.append($0.name) }
    v.onClose = { closed += 1 }

    func spin(_ t: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
    func send(_ type: NSEvent.EventType, _ p: NSPoint) {
        let e = NSEvent.mouseEvent(with: type, location: v.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                   windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        switch type {
        case .leftMouseDown: v.mouseDown(with: e)
        case .leftMouseUp: v.mouseUp(with: e)
        default: v.mouseDragged(with: e)
        }
    }
    func click(_ p: NSPoint) { send(.leftMouseDown, p); send(.leftMouseUp, p); spin(0.4) }
    func id(_ n: String) -> UUID { model.layout.allRefs.first { $0.name == n }!.id }
    func at(_ n: String) -> NSPoint { v.center(of: id(n))! }
    func drag(_ from: NSPoint, _ path: [(NSPoint, TimeInterval)]) {
        send(.leftMouseDown, from)
        for (p, t) in path { send(.leftMouseDragged, p); spin(t) }
        send(.leftMouseUp, path.last!.0)
        spin(0.4)
    }
    func cmd(_ s: String) { _ = v.control(v.searchField, textView: NSTextView(), doCommandBy: Selector((s))) }
    func type(_ s: String) {
        v.searchField.stringValue = s
        v.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: v.searchField))
    }
    func page(_ i: Int) -> [String] { names(model.layout.pages[i]) }
    func intact(_ m: String, line: Int = #line) {
        check(model.layout.allRefs.count == 80 && Set(model.layout.allRefs.map(\.name)).count == 80, "不丢不重：" + m, line: line)
    }

    check(v.pageCount == 3 && v.visibleTitles.count == 35, "分页显示")
    click(at("A08"))
    check(launched == ["A08"], "点击启动 \(launched)")
    click(NSPoint(x: 20, y: 500))
    check(closed == 1, "点空白关闭")

    send(.leftMouseDown, at("A09")); check(v.hasPressedTile, "按下变暗")
    v.rightMouseDown(with: NSEvent.mouseEvent(with: .rightMouseDown, location: v.convert(NSPoint(x: 20, y: 500), to: nil), modifierFlags: [], timestamp: 0,
                                              windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    check(!v.hasPressedTile, "右键打断后恢复")
    send(.leftMouseUp, at("A09")); check(launched.count == 1 && closed == 1, "被打断的点击不生效")
    send(.leftMouseDown, at("A09")); v.prepareToShow(); check(!v.hasPressedTile, "按住时关闭也恢复")
    send(.leftMouseUp, at("A09")); check(launched.count == 1, "关闭后松手不启动")
    // 键盘
    cmd("moveRight:"); cmd("moveRight:"); cmd("moveDown:")
    check(v.selectedTitle == "A08", "方向键 \(v.selectedTitle ?? "-")")
    cmd("insertNewline:")
    check(launched.last == "A08" && launched.count == 2, "⏎ 启动选中项")
    cmd("moveToRightEndOfLine:"); check(v.currentPage == 1, "⌘→")
    cmd("moveToLeftEndOfLine:"); check(v.currentPage == 0, "⌘←")
    type("a42"); check(v.visibleTitles == ["A42"] && v.selectedTitle == "A42", "搜索")
    cmd("insertNewline:"); check(launched.last == "A42", "搜索后 ⏎")
    cmd("cancelOperation:"); check(v.query.isEmpty && closed == 1 && v.visibleTitles.count == 35, "Esc 先清空搜索")
    cmd("cancelOperation:"); check(closed == 2, "Esc 再关闭")
    let ime = NSTextView()
    ime.setMarkedText("wei", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: 0, length: 0))
    check(!v.control(v.searchField, textView: ime, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        && !v.control(v.searchField, textView: ime, doCommandBy: #selector(NSResponder.cancelOperation(_:))), "输入法组词时不拦截 ⏎ / Esc")

    spin(0.4)
    // 拖拽重排：A00 放到 A03 右侧
    let gap = (at("A01").x - at("A00").x) / 2
    let a3 = at("A03")
    drag(at("A00"), [(NSPoint(x: a3.x + gap * 0.85, y: a3.y), 0.4)])
    check(Array(page(0).prefix(5)) == ["A01", "A02", "A03", "A00", "A04"], "拖拽重排 \(page(0).prefix(5))")
    drag(at("A00"), [(NSPoint(x: at("A01").x - gap * 0.85, y: at("A01").y), 0.4)])
    check(Array(page(0).prefix(3)) == ["A00", "A01", "A02"], "向前拖 \(page(0).prefix(3))")
    intact("重排")
    // 点空白拖动翻页
    let blank = NSPoint(x: 700, y: 960)
    drag(blank, [(NSPoint(x: 500, y: 960), 0.05), (NSPoint(x: 150, y: 960), 0.05)])
    check(v.currentPage == 1, "拖空白翻页")
    cmd("moveToBeginningOfLine:"); spin(0.4)
    // 叠放创建文件夹
    drag(at("A05"), [(at("A06"), 0.4)])
    check(page(0)[5] == "[工具]", "叠放建文件夹，按类别起名 \(page(0).prefix(7))")
    check(v.isFolderOpen && v.visibleTitles == ["A06", "A05"], "新建后自动展开")
    check(v.folderTitle.currentEditor()?.selectedRange.length == 2, "新建后光标在名字上并全选")
    _ = v.control(v.folderTitle, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    check(v.isFolderOpen && v.folderTitle.currentEditor() == nil, "名字上按 Esc 只退出编辑")
    cmd("cancelOperation:"); spin(0.4)
    check(!v.isFolderOpen && closed == 2, "Esc 只收起文件夹")
    intact("建文件夹")
    func folder() -> Folder? { for case .folder(let f) in model.layout.pages.joined() { return f }; return nil }
    // 拖入、快速松手也算数
    drag(at("A07"), [(v.center(of: folder()!.id)!, 0.02)])
    check(folder()!.apps.map(\.name) == ["A06", "A05", "A07"], "拖入文件夹 \(folder()!.apps.map(\.name))")
    // 打开、改名、文件夹内启动
    click(v.center(of: folder()!.id)!)
    check(v.isFolderOpen && v.visibleTitles == ["A06", "A05", "A07"], "打开文件夹")
    v.folderTitle.stringValue = "常用"
    v.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: v.folderTitle))
    check(folder()!.name == "常用", "改名")
    click(at("A05")); check(launched.last == "A05", "文件夹内启动")
    // 文件夹内重排
    drag(at("A06"), [(NSPoint(x: at("A07").x + 60, y: at("A07").y), 0.4)])
    check(folder()!.apps.map(\.name) == ["A05", "A07", "A06"], "文件夹内重排 \(folder()!.apps.map(\.name))")
    check(v.isFolderOpen, "重排后文件夹仍开着")
    // 拖出到主网格：落在 A00 左侧
    drag(at("A07"), [(NSPoint(x: 760, y: 900), 0.5), (NSPoint(x: 400, y: 800), 0.3), (NSPoint(x: 125, y: 190), 0.4)])
    check(!v.isFolderOpen && folder()!.apps.map(\.name) == ["A05", "A06"], "拖出文件夹 \(folder()!.apps.map(\.name))")
    check(page(0).first == "A07", "拖出后的位置 \(page(0).prefix(3))")
    intact("拖出文件夹")
    // 拖拽中 Esc 取消
    let before = model.layout
    send(.leftMouseDown, at("A10")); send(.leftMouseDragged, at("A20")); spin(0.4)
    cmd("cancelOperation:")
    send(.leftMouseUp, at("A20")); spin(0.3)
    check(model.layout == before && closed == 2 && !v.isDragging, "拖拽中 Esc 只取消拖拽")
    // 拖到边缘跨页
    drag(at("A10"), [(NSPoint(x: 1505, y: 480), 0.9), (NSPoint(x: 700, y: 480), 0.4)])
    check(page(1).contains("A10") && !page(0).contains("A10") && v.currentPage == 1, "跨页拖拽")
    intact("跨页")
    // 拖到末尾新页
    cmd("moveToEndOfLine:"); spin(0.4)
    let n = model.layout.pages.count
    let last = page(n - 1).last!
    drag(at(last), [(NSPoint(x: 1505, y: 480), 0.9), (NSPoint(x: 700, y: 480), 0.4)])
    check(model.layout.pages.count == n + 1 && page(n) == [last], "拖出新页 \(model.layout.pages.map(\.count))")
    intact("新页")
    // 拖空一页后自动回收
    drag(at(last), [(NSPoint(x: 5, y: 480), 0.9), (NSPoint(x: 700, y: 480), 0.4)])
    check(model.layout.pages.count == n && v.currentPage == n - 1, "空页回收 \(model.layout.pages.map(\.count)) 第\(v.currentPage)页")
    intact("空页回收")
    // 清空文件夹
    v.prepareToShow()
    while v.currentPage > 0 { cmd("moveToBeginningOfLine:") }
    spin(0.4)
    // 停在文件夹上自动展开，放到指定位置
    drag(at("A01"), [(v.center(of: folder()!.id)!, 1.0), (NSPoint(x: 760, y: 500), 0.1)])
    check(v.isFolderOpen && folder()!.apps.count == 3 && folder()!.apps.contains { $0.name == "A01" }, "停留展开后放入 \(folder()!.apps.map(\.name))")
    intact("停留展开")
    // 展开后又拖出来：等于没放进去
    click(NSPoint(x: 760, y: 930))
    let keep = folder()!.apps.map(\.name)
    drag(at("A02"), [(v.center(of: folder()!.id)!, 1.0), (NSPoint(x: 760, y: 900), 0.5), (NSPoint(x: 125, y: 190), 0.4)])
    check(!v.isFolderOpen && folder()!.apps.map(\.name) == keep && page(0).first == "A02", "展开后拖出来 \(page(0).prefix(3))")
    intact("展开后拖出")
    // 展开后按 Esc：恢复原样
    let beforeSpring = model.layout
    send(.leftMouseDown, at("A03")); send(.leftMouseDragged, v.center(of: folder()!.id)!); spin(1.0)
    check(v.isFolderOpen && v.isDragging, "拖拽中展开")
    cmd("cancelOperation:"); send(.leftMouseUp, NSPoint(x: 760, y: 500)); spin(0.3)
    check(model.layout == beforeSpring, "展开后取消，布局不变")
    v.prepareToShow(); spin(0.3)
    // 拖到只剩一个：解散
    for _ in 0..<2 {
        click(v.center(of: folder()!.id)!)
        let name = folder()!.apps[0].name
        drag(at(name), [(NSPoint(x: 760, y: 900), 0.5), (NSPoint(x: 125, y: 190), 0.4)])
    }
    check(folder() == nil, "只剩一个时解散")
    intact("清空文件夹")
    // 搜索时打开文件夹、有文件夹时输入文字
    drag(at(page(0)[1]), [(at(page(0)[2]), 0.4)])
    check(v.isFolderOpen && folder()?.name == "未命名", "没有类别时叫未命名")
    type("a79"); check(!v.isFolderOpen && v.visibleTitles == ["A79"], "文件夹里直接输入即搜索")
    v.prepareToShow(); check(v.query.isEmpty && v.visibleTitles.count > 1, "再次呼出时清空")
    // 右键菜单
    spin(0.4)
    func titles(_ p: NSPoint) -> [String] { v.contextMenu(at: p)?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? [] }
    func pick(_ p: NSPoint, _ t: String) { let m = v.contextMenu(at: p)!; m.performActionForItem(at: m.indexOfItem(withTitle: t)); spin(0.4) }
    var revealed: [String] = []
    v.onReveal = { revealed.append($0.name) }
    let some = page(0)[0]
    check(titles(at(some)) == ["打开", "在访达中显示", "从主屏幕移除", "移到废纸篓"], "App 菜单 \(titles(at(some)))")
    check(v.contextMenu(at: at(some))!.items.map(\.isSeparatorItem) == [false, false, true, false, false], "只有一条分割线")
    var trashed: [String] = []
    v.onTrash = { trashed.append($0.name) }
    pick(at(some), "移到废纸篓"); check(trashed == [some] && model.resolved.count == 80, "移到废纸篓交给上层，界面不自己删")
    let sys = InstalledApp(path: "/System/Applications/Calendar.app", bundleID: "com.apple.iCal", name: "日历")
    let user = InstalledApp(path: "/Applications/X.app", bundleID: "x", name: "X")
    let me = InstalledApp(path: "/Applications/Deckfold.app", bundleID: Bundle.main.bundleIdentifier, name: "me")
    check(!Trash.canTrash(sys) && Trash.canTrash(user) && (Bundle.main.bundleIdentifier == nil || !Trash.canTrash(me)), "系统 App、自己不能移")
    check(!Trash.canTrash(InstalledApp(path: "/Applications/Safari.app", bundleID: "com.apple.Safari", name: "Safari")), "Safari 也是系统的（实际在 /System 下）")
    check(Trash.outcome(status: 0, stderr: "", gone: false) == .moved && Trash.outcome(status: 1, stderr: "x", gone: true) == .moved, "成功")
    check(Trash.outcome(status: 1, stderr: "execution error: 用户已取消。 (-128)\n", gone: false) == .cancelled, "密码框取消")
    check(Trash.outcome(status: 1, stderr: "execution error: Not authorized to send Apple events to Finder. (-1743)\n", gone: false) == .notAllowed, "没授权")
    check(Trash.outcome(status: 1, stderr: "0:5: execution error: Finder got an error: 出错了。 (-10000)\n", gone: false) == .failed("Finder got an error: 出错了。 (-10000)"), "其他错误原样转述")
    check(Trash.isRunning(InstalledApp(path: "/System/Library/CoreServices/Finder.app", bundleID: nil, name: "访达")) && !Trash.isRunning(user), "识别正在运行")
    check(titles(v.center(of: folder()!.id)!) == ["打开", "重命名"], "文件夹菜单")
    // 空白处菜单
    var shownAll: [UUID] = []
    var quits = 0, settingsOpened = 0
    v.moreMenu = {
        var a = MainMenu.Actions()
        a.showAll = { shownAll = model.showAllHidden(); if shownAll.count == 1 { v.locate(shownAll[0]) } }
        a.openSettings = { settingsOpened += 1 }; a.quit = { quits += 1 }
        return MainMenu.build(hasRemoved: !model.hiddenApps.isEmpty, a)
    }
    func mTitles() -> [String] { v.moreMenu!()!.items.filter { !$0.isSeparatorItem }.map(\.title) }
    func mPick(_ t: String) { let m = v.moreMenu!()!; m.performActionForItem(at: m.indexOfItem(withTitle: t)); spin(0.4) }
    let empty = NSPoint(x: 20, y: 500)
    check(mTitles() == ["设置…", "退出"] && !v.moreMenu!()!.items.contains(where: \.isSeparatorItem), "没有移除的 App 时只有设置、退出（捏合、登录时打开在设置里）\(mTitles())")
    let dom = "local.deckfold.check." + UUID().uuidString, ud = UserDefaults(suiteName: dom)!
    for (l, n) in [(Language.system, 0), (.english, 1), (.chinese, 1), (.system, 0)] {
        l.save(ud); check(Language.current(ud, domain: dom) == l && ((ud.persistentDomain(forName: dom)?["AppleLanguages"] as? [String])?.count ?? 0) == n, "语言存取 \(l)")
    }
    ud.set(["zh-Hant-TW"], forKey: "AppleLanguages"); check(Language.current(ud, domain: dom) == .chinese, "系统设置里选的也认")
    ud.removePersistentDomain(forName: dom)
    mPick("设置…"); mPick("退出"); check(settingsOpened == 1 && quits == 1, "设置、退出")
    // 右上角「⋯」
    var menus: [(NSMenu, NSPoint)] = []
    v.presentMenu = { menus.append(($0, $1)) }
    let mf = v.moreFrame!, mp = NSPoint(x: mf.midX, y: mf.midY)
    check(mf.maxX <= 1512 && mf.midY == 24 + 14 + 14, "按钮在右上角，与搜索框同一行 \(mf)")
    click(mp)
    check(menus.count == 1 && menus[0].0.items.filter { !$0.isSeparatorItem }.map(\.title) == ["设置…", "退出"] && closed == 2, "点按钮弹出同一个菜单，启动器不关闭")
    check(menus[0].1.x + menus[0].0.size.width <= 1512, "菜单不超出屏幕")
    type("a7"); check(v.moreFrame != nil, "搜索时照常显示"); v.prepareToShow()
    click(v.center(of: folder()!.id)!); check(v.moreFrame == nil, "展开文件夹时隐藏")
    cmd("cancelOperation:"); spin(0.4); check(v.moreFrame != nil, "收起后恢复")
    let dp = at(page(0)[0])
    send(.leftMouseDown, dp); send(.leftMouseDragged, NSPoint(x: dp.x + 40, y: dp.y)); check(v.moreFrame == nil, "拖图标时隐藏")
    cmd("cancelOperation:"); send(.leftMouseUp, dp); spin(0.6); check(v.moreFrame != nil, "拖完恢复")
    for q in [empty, NSPoint(x: 756, y: 50), NSPoint(x: 1300, y: 900)] { check(v.contextMenu(at: q) == nil, "空白处右键没有菜单") }
    v.prepareToShow()
    let gone = page(0)[0]
    model.setHidden(id(gone), true); spin(0.3)
    check(mTitles() == ["显示已移除的 App", "设置…", "退出"] && v.moreMenu!()!.items[0].submenu == nil
        && v.moreMenu!()!.items.map(\.isSeparatorItem) == [false, true, false, false], "有移除的才显示，没有二级菜单，下面一条分割线")
    mPick("显示已移除的 App")
    check(v.selectedTitle == gone && model.hiddenApps.isEmpty && closed == 2, "加回并定位，启动器不关闭")
    let beforeAll = model.layout
    for n in [page(0)[0], page(1)[3], page(2)[0], folder()!.apps[0].name] { model.setHidden(id(n), true) }
    mPick("显示已移除的 App")
    check(shownAll.count == 4 && model.hiddenApps.isEmpty && model.layout == beforeAll, "多个一次全部显示，都回到原位")
    check(mTitles().first == "设置…", "加回后这一项消失")
    v.prepareToShow(); spin(0.3)
    pick(at(some), "打开"); check(launched.last == some, "菜单打开")
    pick(at(some), "在访达中显示"); check(revealed == [some], "在访达中显示")
    pick(v.center(of: folder()!.id)!, "重命名"); check(v.isFolderOpen, "重命名会展开文件夹")
    v.prepareToShow(); spin(0.3)
    let beforeHide = model.layout
    pick(at(some), "从主屏幕移除")
    check(!v.visibleTitles.contains(some) && model.hiddenApps.map(\.name) == [some], "隐藏后不显示")
    type(some); check(v.visibleTitles == [some] && titles(at(some)).contains("添加到主屏幕"), "隐藏的仍能搜到")
    v.prepareToShow()
    model.rescanned(apps); check(!v.visibleTitles.contains(some), "重扫后仍隐藏")
    type(some); pick(at(some), "添加到主屏幕")
    check(model.layout == beforeHide && v.query.isEmpty && v.visibleTitles.first == some && v.selectedTitle == some, "添加后定位到原位并选中")
    let far = page(2)[0]
    model.setHidden(id(far), true); type(far); pick(at(far), "添加到主屏幕")
    check(v.currentPage == 2 && v.selectedTitle == far, "在别的页：翻过去 \(v.currentPage)")
    let inner = folder()!.apps[1].name
    model.setHidden(id(inner), true); type(inner); pick(at(inner), "添加到主屏幕")
    check(v.isFolderOpen && v.selectedTitle == inner, "在文件夹里：展开并选中")
    v.prepareToShow(); spin(0.4)
    check(v.currentPage == 0 && model.layout == beforeHide, "布局不变")
    for r in folder()!.apps { model.setHidden(r.id, true) }
    check(!v.visibleTitles.contains("未命名") && model.hiddenApps.count == 2, "整个文件夹都隐藏时不显示文件夹")
    for r in model.hiddenApps { model.setHidden(r.id, false) }
    check(model.layout == beforeHide, "文件夹恢复")
    spin(0.3)
    // 卸载 / 重装
    model.rescanned(Array(apps.dropFirst(40))); spin(0.3)
    check(model.resolved.count == 40, "卸载后只剩 40 个")
    model.rescanned(apps); spin(0.3)
    intact("重装")
    check(model.layout.allRefs.filter(\.isUnopened).count == 40, "卸载后重装回到原位，带蓝点")
    // 新装的 App 小蓝点：打开后清掉
    let fresh = InstalledApp(path: "/Applications/New.app", bundleID: "t.new", name: "New")
    model.rescanned(apps + [fresh]); spin(0.3)
    func freshRef() -> AppRef? { model.layout.allRefs.first { $0.path == fresh.path } }
    check(freshRef()?.isUnopened == true, "新装的有标记")
    model.opened(path: "/Applications/A00.app"); check(freshRef()?.isUnopened == true, "打开别的不影响")
    model.opened(path: fresh.path); check(freshRef()?.isUnopened == false, "打开后去掉标记")
    model.rescanned(apps); spin(0.3)
    // 面板参数
    check(w.level.rawValue < Int(CGWindowLevelForKey(.dockWindow)) && w.level.rawValue > NSWindow.Level.floating.rawValue && w.canBecomeKey
        && w.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]), "面板层级")
}

/// 走窗口的真实派发（hitTest → 跟踪视图），不直接调用视图方法。
func dispatchChecks() {
    _ = NSApplication.shared
    let apps = (0..<40).map { app(String(format: "B%02d", $0)) }
    let model = AppModel(installed: apps)
    var l = model.layout
    for i in 1...3 { l.merge(l.pages[0].first { names([$0]) == [String(format: "B%02d", i)] }!.id, onto: i == 1 ? l.pages[0][0].id : l.folder(containing: model.layout.pages[0][0].id)!.id) }
    model.commit(l)
    let v = LauncherView(model: model), w = OverlayPanel()
    w.setFrame(NSRect(x: 0, y: 0, width: 1512, height: 982), display: false)
    w.contentView = v
    w.alphaValue = 0
    w.ignoresMouseEvents = true
    w.orderFrontRegardless()
    v.layoutSubtreeIfNeeded()
    func spin(_ t: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
    func send(_ type: NSEvent.EventType, _ p: NSPoint) {
        w.sendEvent(NSEvent.mouseEvent(with: type, location: v.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    }
    let fid = model.layout.folder(containing: model.layout.allRefs[0].id)!.id
    let c = v.center(of: fid)!
    send(.leftMouseDown, c); send(.leftMouseUp, c); spin(0.6)
    check(v.isFolderOpen, "真实派发：点开文件夹")
    let a = model.layout.folder(fid)!.apps[0]
    let from = v.center(of: a.id)!
    send(.leftMouseDown, from)
    send(.leftMouseDragged, NSPoint(x: from.x + 30, y: from.y + 10)); spin(0.05)
    send(.leftMouseDragged, NSPoint(x: 760, y: 900)); spin(1.0)
    check(!v.isFolderOpen && v.isDragging, "真实派发：拖出文件夹")
    send(.leftMouseDragged, NSPoint(x: 700, y: 700)); spin(0.3)
    send(.leftMouseUp, NSPoint(x: 700, y: 700)); spin(0.6)
    check(!v.isDragging, "真实派发：松手后拖拽结束（没有卡住）")
    check(!v.isSettling && v.subviews.filter { String(describing: type(of: $0)) == "TileView" }.isEmpty, "落位动画结束，没有残影")
    check(model.layout.folder(containing: a.id) == nil, "真实派发：App 已移到主屏幕")
    // 朝程序坞拖、还没碰到就松手：飞回原位，布局不变
    v.dockInsets = NSEdgeInsets(top: 0, left: 0, bottom: 80, right: 0); v.layoutSubtreeIfNeeded(); spin(0.3)
    let before = model.layout, mover = model.layout.pages[0][1].id
    let mp = v.center(of: mover)!, near = NSPoint(x: 760, y: 982 - 80 - 40)
    send(.leftMouseDown, mp)
    send(.leftMouseDragged, NSPoint(x: mp.x + 30, y: mp.y + 10)); spin(0.05)
    send(.leftMouseDragged, NSPoint(x: 760, y: 700)); spin(0.3)
    send(.leftMouseDragged, near); spin(0.3)
    check(v.isDragging, "靠近程序坞还在拖（没碰到不交给系统）")
    send(.leftMouseUp, near); spin(0.8)
    check(!v.isDragging && model.layout == before, "靠近程序坞松手：回到原位，不挪到最后一排")
    // 从文件夹里直接往下拖到程序坞附近：文件夹照样收起
    let fid2 = model.layout.pages[0].map(\.id).first { model.layout.folder($0) != nil }!
    let c2 = v.center(of: fid2)!
    send(.leftMouseDown, c2); send(.leftMouseUp, c2); spin(0.6)
    let app2 = model.layout.folder(fid2)!.apps[0].id, before2 = model.layout
    let from2 = v.center(of: app2)!
    send(.leftMouseDown, from2)
    send(.leftMouseDragged, NSPoint(x: from2.x + 30, y: from2.y + 10)); spin(0.05)
    send(.leftMouseDragged, near); spin(1.0)
    check(!v.isFolderOpen && v.isDragging, "从文件夹直接拖到程序坞附近：文件夹收起")
    send(.leftMouseUp, near); spin(0.8)
    check(!v.isDragging, "从文件夹拖到程序坞附近后松手：拖拽结束")
    check(model.layout.folder(containing: app2)?.id == fid2 && model.layout == before2, "没碰到程序坞就松手：App 回到原来的文件夹，布局不变")
    // 先从文件夹右边出去（开始停顿计时），再往下进程序坞附近：立即收起
    let c3 = v.center(of: fid2)!
    send(.leftMouseDown, c3); send(.leftMouseUp, c3); spin(0.6)
    let app3 = model.layout.folder(fid2)!.apps[0].id
    let from3 = v.center(of: app3)!
    send(.leftMouseDown, from3)
    send(.leftMouseDragged, NSPoint(x: from3.x + 30, y: from3.y + 10)); spin(0.05)
    send(.leftMouseDragged, NSPoint(x: 1490, y: 500)); spin(0.1)
    check(v.isFolderOpen, "从文件夹旁边出去：先停一下，还没收起")
    send(.leftMouseDragged, NSPoint(x: 1490, y: near.y)); spin(0.1)
    check(!v.isFolderOpen && v.isDragging, "接着往下进程序坞附近：立即收起")
    send(.leftMouseUp, NSPoint(x: 1490, y: near.y)); spin(0.8)
    check(!v.isDragging && model.layout.folder(containing: app3)?.id == fid2, "从旁边出去再往下松手：回到文件夹")
    // 30 个 App 的文件夹：每页 4 排，分两页，面板在程序坞上方
    var big = model.layout
    let loose = big.pages[0].filter { big.folder($0.id) == nil }.map(\.id)
    let fid4 = big.merge(loose[1], onto: loose[0])!
    for id in loose.dropFirst(2).prefix(28) { _ = big.merge(id, onto: fid4) }
    model.commit(big); v.layoutSubtreeIfNeeded(); spin(0.3)
    check(model.layout.folder(fid4)?.apps.count == 30, "满文件夹：30 个 App")
    let c4 = v.center(of: fid4)!
    send(.leftMouseDown, c4); send(.leftMouseUp, c4); spin(0.6)
    check(v.isFolderOpen && v.folderPageSizes == [28, 2], "大文件夹：每页 4 排，分两页 \(v.folderPageSizes)")
    check(v.folderPanelFrame.maxY + 10 < 982 - 80, "大文件夹：面板在程序坞上方 \(v.folderPanelFrame.maxY)")
    v.dockInsets = NSEdgeInsets(top: 0, left: 0, bottom: 300, right: 0); v.layoutSubtreeIfNeeded()
    check(v.folderPanelFrame.maxY + 10 < 982 - 300, "程序坞很大：面板照样让位 \(v.folderPanelFrame.maxY)")
    v.dockInsets = NSEdgeInsets(top: 0, left: 0, bottom: 80, right: 0); v.layoutSubtreeIfNeeded()
    // 在文件夹第二页里拖动：位置按每页 28 个算
    _ = v.control(v.searchField, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveToEndOfLine(_:))); spin(0.6)
    check(v.currentPage == 1, "大文件夹翻到第二页")
    let apps4 = model.layout.folder(fid4)!.apps.map(\.id)
    let p28 = v.center(of: apps4[28])!, p29 = v.center(of: apps4[29])!
    send(.leftMouseDown, p29)
    send(.leftMouseDragged, NSPoint(x: p29.x - 20, y: p29.y + 10)); spin(0.05)
    send(.leftMouseDragged, NSPoint(x: p28.x - 30, y: p28.y)); spin(0.5)
    send(.leftMouseUp, NSPoint(x: p28.x - 30, y: p28.y)); spin(0.8)
    let after4 = model.layout.folder(fid4)!.apps.map(\.id)
    check(after4.count == 30 && after4[28] == apps4[29] && after4[29] == apps4[28] && Array(after4.prefix(28)) == Array(apps4.prefix(28)), "文件夹第二页里换位置")
    v.prepareToShow(); spin(0.4)
    // 拖着停在文件夹上：展开后光标在面板外也不会自己关上，松手放进文件夹
    var plain = model.layout
    for f in plain.pages[0].compactMap({ plain.folder($0.id) }) { for a in f.apps { plain.extract(a.id, from: f.id, page: 0, slot: 99, present: model.present) } }
    model.commit(plain); spin(0.4)
    while v.currentPage > 0 { _ = v.control(v.searchField, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveToBeginningOfLine(_:))) }
    spin(0.4)
    func lift(_ id: UUID) { let q = v.center(of: id)!; send(.leftMouseDown, q); send(.leftMouseDragged, NSPoint(x: q.x + 8, y: q.y + 2)) }
    func folderAt(_ slot: Int) -> UUID {
        var l = model.layout
        let id = l.merge(l.pages[0][slot + 1].id, onto: l.pages[0][slot].id)!
        l.merge(l.pages[0][slot + 1].id, onto: id)
        model.commit(l); spin(0.4)
        return id
    }
    let corner = folderAt(0), cornerAt = v.center(of: corner)!, in1 = model.layout.pages[0][4].id
    lift(in1); send(.leftMouseDragged, cornerAt); spin(1.6)
    check(v.isFolderOpen && !NSPointInRect(cornerAt, v.folderPanelFrame), "停在角上的文件夹：展开后不自己关上")
    send(.leftMouseUp, cornerAt); spin(0.6)
    check(model.layout.folder(containing: in1)?.id == corner, "光标没进面板就松手：放进文件夹")
    v.prepareToShow(); spin(0.4)
    // 主屏幕的 App 经过展开的文件夹，再朝程序坞去、没碰到就松手：回原位
    let passer = model.layout.pages[0][3].id, beforePass = model.layout
    lift(passer); send(.leftMouseDragged, cornerAt); spin(1.0)
    check(v.isFolderOpen, "经过文件夹时展开")
    send(.leftMouseDragged, near); spin(0.3); send(.leftMouseDragged, near)
    func ghost() -> CALayer? { v.subviews.last { String(describing: type(of: $0)) == "TileView" }?.layer }
    check(!v.isFolderOpen && v.isDragging, "往程序坞去：文件夹收起")
    send(.leftMouseUp, near); spin(0.8)
    check(model.layout == beforePass, "经过文件夹再拖向程序坞、没放进去：回原位")
    // 缩小过的图标飞回文件夹：从松手时的大小接着缩，不先变大
    send(.leftMouseDown, cornerAt); send(.leftMouseUp, cornerAt); spin(0.6)
    lift(model.layout.folder(corner)!.apps[0].id); send(.leftMouseDragged, near); spin(0.4); send(.leftMouseDragged, near)
    let small = ghost()?.transform.m11 ?? 0
    send(.leftMouseUp, near)
    let start = ((ghost()?.animation(forKey: "scale") as? CABasicAnimation)?.fromValue as? NSValue)?.caTransform3DValue.m11 ?? 0
    check(small < 0.9 && abs(small - start) < 0.02, "飞回文件夹从松手时的大小开始 \(small) → \(start)")
    spin(0.6)
    // 拖到屏幕边缘翻页后，不离开边缘直接松手：放在眼前这一页
    let edger = model.layout.pages[0][2].id
    func pageOf(_ id: UUID) -> Int? { model.layout.pages.firstIndex { $0.contains { $0.id == id } } }
    lift(edger); send(.leftMouseDragged, NSPoint(x: 1500, y: 400)); spin(0.9)
    send(.leftMouseUp, NSPoint(x: 1500, y: 400)); spin(0.8)
    check(v.currentPage == 1 && pageOf(edger) == 1, "边缘翻页后直接松手：放在眼前这一页")
    v.prepareToShow(); while v.currentPage > 0 { _ = v.control(v.searchField, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveToBeginningOfLine(_:))) }
    // 程序坞在右边：停在那一侧能翻页，没翻页就松手则回原位
    v.dockInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 80); v.layoutSubtreeIfNeeded(); spin(0.4)
    let sider = model.layout.pages[0][2].id, beforeSide = model.layout, side = NSPoint(x: 1512 - 80 - 70, y: 400)
    lift(sider); send(.leftMouseDragged, side); spin(0.3); send(.leftMouseUp, side); spin(0.8)
    check(v.currentPage == 0 && model.layout == beforeSide, "程序坞在右边、没碰到就松手：回原位")
    lift(sider); send(.leftMouseDragged, side); spin(0.9)
    check(v.currentPage == 1 && v.isDragging, "程序坞在右边：停在那一侧能翻页")
    send(.leftMouseUp, side); spin(0.8)
    check(pageOf(sider) == 1, "程序坞在右边：翻页后松手放在眼前这一页")
    v.prepareToShow(); spin(0.4)
    v.dockInsets = NSEdgeInsets(); v.layoutSubtreeIfNeeded()
    // 任何位置的鼠标事件都归主视图，只有两个输入框例外
    for p in [c, NSPoint(x: 760, y: 500), NSPoint(x: 5, y: 5)] { check(v.hitTest(v.convert(p, to: v.superview)) === v, "命中归主视图 \(p)") }
    w.orderOut(nil)
}

func guideChecks() {
    _ = NSApplication.shared
    let model = AppModel(installed: (0..<10).map { app("G\($0)") })
    let v = LauncherView(model: model), w = OverlayPanel()
    w.setFrame(NSRect(x: 0, y: 0, width: 1512, height: 982), display: false)
    w.contentView = v
    var pinch: Bool? = false, login = false, done = 0, changed = 0, opened = 0, launched = 0, closed = 0, usable = true
    v.onLaunch = { _ in launched += 1 }; v.onClose = { closed += 1 }
    func start() {
        var a = OnboardingView.Actions()
        a.hotKey = { ("⌥Space", usable) }; a.changeHotKey = { changed += 1 }
        a.startup.openTrackpadSettings = { opened += 1 }; a.startup.pinch = { pinch }; a.startup.setPinch = { pinch = $0 }
        a.startup.loginItem = { login }; a.startup.setLoginItem = { login = $0 }
        a.done = { done += 1; v.endOverlay() }
        v.startOverlay(OnboardingView(a))
        v.layoutSubtreeIfNeeded()
    }
    func controls(_ n: NSView) -> [NSControl] { n.subviews.flatMap { (($0 as? NSButton ?? $0 as? NSSwitch).map { [$0] } ?? []) + controls($0) } }
    func press(_ t: String) { (controls(v.onboarding!).first { ($0 as? NSButton)?.title == t } as! NSButton).performClick(nil) }
    func switches() -> [NSSwitch] { controls(v.onboarding!).compactMap { $0 as? NSSwitch } }
    func flip(_ s: NSSwitch) { s.state = s.state == .on ? .off : .on; s.sendAction(s.action, to: s.target) }
    func key(_ c: UInt16) {
        v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                         characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: c)!)
    }
    start(); v.prepareToShow()
    check(v.onboarding!.titleText == "欢迎使用 Deckfold" && v.onboarding!.rowCount == 3, "一页三项")
    func images(_ n: NSView) -> [NSImageView] { n.subviews.flatMap { (($0 as? NSImageView).map { [$0] } ?? []) + images($0) } }
    check(images(v.onboarding!).count == 4 && images(v.onboarding!).allSatisfy { ($0.image?.size.width ?? 0) > 0 }, "App 图标和每行的图标都存在（系统没有的符号会显示成空白）")
    check(w.firstResponder === v, "引导期间焦点不在搜索框")
    check(switches().count == 2 && switches().allSatisfy { $0.state == .off }, "两个开关，默认关")
    press("更改…"); check(changed == 1, "更改快捷键")
    for c in controls(v.onboarding!) {
        let p = c.convert(NSPoint(x: c.bounds.midX, y: c.bounds.midY), to: v.superview)
        check(v.hitTest(p) === c, "控件能点到：\((c as? NSButton)?.title ?? "开关")")
        let f = c.convert(c.bounds, to: v); check(v.bounds.contains(f), "控件在屏幕内")
    }
    let mid = v.center(of: model.layout.allRefs[0].id)!
    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let e = NSEvent.mouseEvent(with: t, location: v.convert(mid, to: nil), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        t == .leftMouseDown ? v.mouseDown(with: e) : v.mouseUp(with: e)
    }
    check(launched == 0 && closed == 0, "引导期间点不到后面的图标")
    flip(switches()[0]); check(login && switches()[0].state == .on, "登录时打开")
    flip(switches()[1]); check(pinch == true && switches()[1].state == .on, "四指捏合")
    press("触控板设置"); check(opened == 1, "打开触控板设置")
    v.prepareToShow(); check(v.onboarding != nil, "关掉再打开，引导还在")
    press("开始使用"); check(done == 1 && v.onboarding == nil && w.firstResponder !== v, "完成后焦点回到搜索框")
    start(); key(0); check(v.onboarding != nil && v.query.isEmpty, "其他键忽略")
    key(36); check(done == 2 && v.onboarding == nil, "回车结束")
    start(); key(53); check(done == 3 && v.onboarding == nil && closed == 0, "Esc 结束，不关闭启动器")
    pinch = nil; usable = false; start()
    check(v.onboarding!.rowCount == 2 && switches().count == 1, "没有触控板接口时两项")
    check(v.onboarding!.hotKeyNote == "这个组合被占用了，请换一个", "快捷键被占用时提示")
    press("开始使用"); check(done == 4, "两项完成")
}

func hotKeyChecks() {
    func c(_ k: UInt32, _ f: NSEvent.ModifierFlags) -> HotKeyConfig { HotKeyConfig(keyCode: k, flags: f) }
    check(HotKeyConfig().label == "⌥Space" && HotKeyConfig() == c(49, .option), "默认")
    check(c(49, [.command, .control, .option, .shift]).label == "⌃⌥⇧⌘Space", "修饰键顺序")
    check(c(0, .command).label == "⌘A" && c(96, []).label == "F5" && c(126, .control).label == "⌃↑", "键名 \(c(0, .command).label)")
    check(!c(0, []).isValid && !c(0, .shift).isValid && c(0, .control).isValid && c(96, []).isValid && c(96, .shift).isValid, "有效性")
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DeckfoldHK-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    check(HotKeyConfig.load(from: dir) == HotKeyConfig(), "没有文件用默认")
    try! c(11, [.control, .command]).save(to: dir)
    check(HotKeyConfig.load(from: dir) == c(11, [.control, .command]), "存取一致")
    let f = dir.appendingPathComponent("config.json"); try! Data("{bad".utf8).write(to: f)
    check(HotKeyConfig.load(from: dir) == HotKeyConfig() && (try! String(contentsOf: f)) == "{bad", "写错用默认，不覆盖文件")
    check(HotKey.probe(c(105, [.control, .option, .shift, .command])) == .ok, "没人用的组合可用")
    print("  ⌘⇧4 系统占用：\(c(21, [.command, .shift]).usedBySystem)，⌥Space 系统占用：\(HotKeyConfig().usedBySystem)")
}
