import AppKit
import DeckfoldCore

/// 启动器主视图：搜索框、主网格、文件夹、拖拽状态机。所有鼠标事件都在这里处理，
/// 这样拖拽途中关闭文件夹、翻页都不会丢失鼠标跟踪。
public final class LauncherView: NSView, NSTextFieldDelegate, NSDraggingSource {
    public let model: AppModel
    public var onLaunch: ((InstalledApp) -> Void)?
    public var onClose: (() -> Void)?
    /// 右上角「⋯」的菜单
    public var moreMenu: (() -> NSMenu?)?
    public var onReveal: ((InstalledApp) -> Void)?
    public var onTrash: ((InstalledApp) -> Void)?

    private let backdrop = NSVisualEffectView()
    private let wallpaper = NSView()
    private let shade = NSView()
    private let content = FlippedView()
    private let searchBox = NSView()
    public let searchField = SearchTextField()
    private let grid = GridView()
    private let results = GridView()
    private let emptyLabel = NSTextField(labelWithString: L("没有结果"))
    private let dots = DotsView()
    private let more = MoreButton(frame: NSRect(x: 0, y: 0, width: 28, height: 28))

    private let folderLayer = FlippedView()
    private let folderPanel = FlippedView()
    private let folderGrid = GridView()
    private let folderDots = DotsView()
    public let folderTitle = FolderTitleField()
    private(set) var openFolder: UUID? { didSet { updateMore() } }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    /// 鼠标事件一律归本视图，只有两个输入框例外。系统按“按下时命中的视图”派发后续的拖动和松手，
    /// 如果命中的是文件夹那层，拖出后它被隐藏，事件就丢了，图标会卡在半空。
    public override func hitTest(_ p: NSPoint) -> NSView? {
        guard let hit = super.hitTest(p) else { return nil }
        if let o = overlay { return o.control(at: convert(p, from: superview)) ?? self }
        return hit.isDescendant(of: searchField) || hit.isDescendant(of: folderTitle) ? hit : self
    }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public init(model: AppModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 1512, height: 982))
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        backdrop.material = .fullScreenUI; backdrop.blendingMode = .behindWindow; backdrop.state = .active
        wallpaper.wantsLayer = true; wallpaper.layer!.contentsGravity = .resizeAspectFill
        shade.wantsLayer = true; shade.layer!.backgroundColor = NSColor.black.withAlphaComponent(0.22).cgColor
        content.wantsLayer = true
        for v in [backdrop, wallpaper, shade, content] { addSubview(v) }

        searchBox.wantsLayer = true
        searchBox.layer!.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        searchBox.layer!.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        searchBox.layer!.borderWidth = 0.5
        searchBox.layer!.cornerRadius = 6
        let glass = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!)
        glass.contentTintColor = NSColor.white.withAlphaComponent(0.75)
        glass.frame = NSRect(x: 7, y: 6, width: 16, height: 16)
        searchField.frame = NSRect(x: 27, y: 4, width: 205, height: 19)
        style(searchField, size: 13)
        searchField.placeholderAttributedString = NSAttributedString(
            string: L("搜索"), attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.6), .font: NSFont.systemFont(ofSize: 13)])
        searchField.delegate = self
        searchBox.addSubview(glass); searchBox.addSubview(searchField)

        emptyLabel.font = .systemFont(ofSize: 22); emptyLabel.textColor = NSColor.white.withAlphaComponent(0.7); emptyLabel.alignment = .center
        more.onPress = { [weak self] in self?.showMore() }
        for v in [grid, results, emptyLabel, dots, searchBox, more] as [NSView] { content.addSubview(v) }

        folderPanel.wantsLayer = true
        folderPanel.layer!.backgroundColor = NSColor(white: 0.45, alpha: 0.55).cgColor
        folderPanel.layer!.cornerRadius = 26
        folderLayer.wantsLayer = true
        style(folderTitle, size: 38)
        folderTitle.font = .systemFont(ofSize: 38, weight: .semibold)
        folderTitle.alignment = .center
        folderTitle.delegate = self
        folderTitle.setAccessibilityLabel(L("文件夹名称"))
        folderPanel.addSubview(folderGrid); folderPanel.addSubview(folderDots)
        folderLayer.addSubview(folderTitle); folderLayer.addSubview(folderPanel)
        folderLayer.isHidden = true
        addSubview(folderLayer)

        grid.onPageChange = { [weak self] in self?.syncDots() }
        results.onPageChange = { [weak self] in self?.syncDots() }
        folderGrid.onPageChange = { [weak self] in
            guard let self else { return }
            folderDots.count = folderGrid.pages.count; folderDots.current = folderGrid.page
        }
        for g in [grid, results, folderGrid] { g.onActivate = { [weak self] in self?.activate($0) } }
        dots.onPick = { [weak self] in self?.base.go(to: $0, animated: true) }
        folderDots.onPick = { [weak self] in self?.folderGrid.go(to: $0, animated: true) }
        model.onChange = { [weak self] in self?.reload(animated: true) }
        reload(animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func style(_ f: NSTextField, size: CGFloat) {
        f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none
        f.textColor = .white; f.font = .systemFont(ofSize: size)
        f.cell?.usesSingleLineMode = true; f.cell?.isScrollable = true
    }

    public func setWallpaper(_ img: CGImage?) {
        wallpaper.layer!.contents = img
        wallpaper.isHidden = img == nil
    }

    /// 刘海 / 菜单栏高度，搜索框要避开
    public var topInset: CGFloat = 24 { didSet { needsLayout = true } }
    /// 程序坞占掉的边（底 / 左 / 右），网格和页码圆点要让开
    public var dockInsets = NSEdgeInsets() { didSet { needsLayout = true } }
    /// 程序坞自动隐藏在左 / 右边（不占位置，贴边才滑出来）。由 AppController 读系统设置后传入，自检里保持 nil
    public var hiddenDockEdge: NSRectEdge?

    public override func layout() {
        super.layout()
        for v in [backdrop, wallpaper, shade, content, folderLayer] as [NSView] { v.frame = bounds }
        overlay?.frame = bounds
        let w = bounds.width, h = bounds.height
        searchBox.frame = NSRect(x: (w - 240) / 2, y: topInset + 14, width: 240, height: 28)
        // 程序坞在右边时，「⋯」对准程序坞的中线，并往上挪一点，离程序坞远些
        more.frame = dockInsets.right > 0
            ? NSRect(x: w - dockInsets.right / 2 - 14, y: topInset + 6, width: 28, height: 28)
            : NSRect(x: w - 28 - 24, y: searchBox.frame.minY, width: 28, height: 28)
        // 底部有程序坞时，页码圆点紧贴在它上方（和旧启动台一样），不再叠加原来的留白
        let top = searchBox.frame.maxY + 22
        let bottom: CGFloat = dockInsets.bottom > 0 ? dockInsets.bottom + 60 : max(64, h * 0.085)
        let left = dockInsets.left, right = dockInsets.right
        for g in [grid, results] {
            g.frame = NSRect(x: left, y: top, width: w - left - right, height: h - top - bottom)
            g.contentInset = (w * 0.075).rounded()
        }
        emptyLabel.frame = NSRect(x: 0, y: h / 2 - 20, width: w, height: 32)
        // 有程序坞时，圆点放在最后一排名字和程序坞正中间（旧启动台就是这样）
        let dotsY = dockInsets.bottom > 0
            ? ((grid.frame.minY + grid.lastLabelBottom) + (h - dockInsets.bottom)) / 2 - 14
            : h - bottom + 4
        dots.frame = NSRect(x: left + (w - left - right) / 2 - 300, y: dotsY, width: 600, height: 28)
        layoutFolder()
    }

    private func layoutFolder() {
        let w = bounds.width, h = bounds.height
        let n = folderGrid.pages.map(\.count).max() ?? 1
        let rows = max(1, (n + Layout.columns - 1) / Layout.columns)
        let multi = folderGrid.pages.count > 1, top = topInset + 130
        // 面板停在程序坞上方，留出余量：否则满文件夹压住程序坞，往下拖既出不了文件夹也进不了程序坞
        let bottom = h - max(50, dockInsets.bottom + 24)
        let maxH = min(h - topInset - 220, bottom - top - 40 - (multi ? 22 : 0))
        let rowH = min(h * 0.155, maxH / CGFloat(rows))
        let ph = rowH * CGFloat(rows) + 40 + (multi ? 22 : 0), pw = w * 0.84
        folderPanel.frame = NSRect(x: (w - pw) / 2, y: min(max(top, (h - ph) / 2), bottom - ph), width: pw, height: ph).integral
        folderTitle.frame = NSRect(x: w / 2 - 250, y: folderPanel.frame.minY - 66, width: 500, height: 50)
        folderGrid.rowsInUse = rows
        folderGrid.contentInset = 16
        folderGrid.frame = NSRect(x: 0, y: 20, width: pw, height: rowH * CGFloat(rows))
        folderDots.frame = NSRect(x: pw / 2 - 200, y: ph - 32, width: 400, height: 24)
        folderGrid.needsLayout = true
    }

    // MARK: 状态

    public var query: String { searchField.stringValue }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var base: GridView { searching ? results : grid }
    private var active: GridView { openFolder != nil ? folderGrid : base }

    func reload(animated: Bool) {
        if drag != nil { cancelDrag() } // 数据在拖拽途中被替换，手上的快照作废
        grid.setPages(model.tiles(model.layout), animated: animated)
        if let id = openFolder {
            if let f = model.layout.folder(id), f.apps.contains(where: model.isShown) {
                folderGrid.setPages(folderTiles(f), animated: animated); layoutFolder()
            } else { closeFolder(animated: false) }
        }
        refreshSearch(keepSelection: true)
    }

    private func folderTiles(_ f: Folder) -> [[Tile]] { model.chunk(f.apps.compactMap(model.shown), by: Layout.folderCapacity) }

    private func refreshSearch(keepSelection: Bool) {
        if searching {
            let r = model.search(query)
            results.setPages(model.chunk(r), animated: false)
            if !keepSelection { results.go(to: 0, animated: false) }
            if !keepSelection || !r.contains(where: { $0.id == results.selectedID }) { results.selectedID = r.first?.id }
            emptyLabel.isHidden = !r.isEmpty
        } else { emptyLabel.isHidden = true }
        grid.isHidden = searching; results.isHidden = !searching
        syncDots()
    }

    private func syncDots() { dots.count = base.pages.count; dots.current = base.page }

    /// 每次呼出：清空搜索、关闭文件夹，停在上次那一页。
    public func prepareToShow() {
        clearPress()
        cancelDrag()
        finishSettling()
        closeFolder(animated: false)
        searchField.stringValue = ""
        grid.selectedID = nil
        refreshSearch(keepSelection: false)
        grid.go(to: grid.page, animated: false)
        focusSearch()
    }
    /// 光标放到文件夹名字上并全选，直接打字就能改名。
    private func editTitle() {
        window?.makeFirstResponder(folderTitle)
        folderTitle.currentEditor()?.selectAll(nil)
    }
    private func focusSearch() { window?.makeFirstResponder(overlay == nil ? searchField : self) }

    private func activate(_ t: Tile) {
        if t.isFolder { open(folder: t.id) }
        else if let app = model.resolved[t.id] { onLaunch?(app) }
    }

    // MARK: 文件夹

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// layout：拖拽途中展开时用预览中的布局。
    func open(folder id: UUID, in layout: Layout? = nil) {
        guard let f = (layout ?? model.layout).folder(id) else { return }
        openFolder = id
        folderTitle.stringValue = f.name
        folderGrid.selectedID = nil
        folderGrid.setPages(folderTiles(f), animated: false)
        folderGrid.go(to: 0, animated: false)
        layoutFolder()
        folderLayer.isHidden = false
        fadeIcons(0, animated: true)
        let a = folderAnimation(id, opening: true)
        folderPanel.layer!.add(a, forKey: "open")
        folderTitle.alphaValue = 0
        folderTitle.animator().alphaValue = 1
        focusSearch()
    }

    func closeFolder(animated: Bool) {
        guard let id = openFolder else { return }
        commitFolderTitle()
        openFolder = nil
        focusSearch()
        folderGrid.hiddenID = nil
        fadeIcons(1, animated: animated)
        let done = { [weak self] in if self?.openFolder == nil { self?.folderLayer.isHidden = true } }
        guard animated else { folderPanel.layer!.removeAllAnimations(); done(); return }
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        folderPanel.layer!.add(folderAnimation(id, opening: false), forKey: "open")
        CATransaction.commit()
        folderTitle.animator().alphaValue = 0
    }

    /// 文件夹展开时主网格的图标完全淡出，搜索框保留。
    private func fadeIcons(_ a: CGFloat, animated: Bool) {
        NSAnimationContext.runAnimationGroup { c in
            c.duration = animated ? 0.2 : 0
            grid.animator().alphaValue = a
            dots.animator().alphaValue = a
        }
        if !animated { grid.alphaValue = a; dots.alphaValue = a }
    }

    /// 从文件夹图标的位置展开 / 收回。
    private func folderAnimation(_ id: UUID, opening: Bool) -> CAAnimation {
        let panel = folderPanel.frame
        let g = CAAnimationGroup()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opening ? 0 : 1; fade.toValue = opening ? 1 : 0
        var parts: [CAAnimation] = [fade]
        if !reduceMotion, let t = base.frameOfTile(id, in: self) {
            let s = max(0.08, t.width / panel.width * 0.6)
            let from = layerTransform(folderPanel, scale: s, center: NSPoint(x: t.midX, y: t.midY))
            let m = CABasicAnimation(keyPath: "transform")
            m.fromValue = opening ? from : CATransform3DIdentity
            m.toValue = opening ? CATransform3DIdentity : from
            parts.append(m)
        }
        g.animations = parts
        g.duration = 0.26
        g.timingFunction = CAMediaTimingFunction(name: opening ? .easeOut : .easeIn)
        if !opening { g.fillMode = .forwards; g.isRemovedOnCompletion = false }
        else { folderPanel.layer!.removeAnimation(forKey: "open") }
        return g
    }

    /// 缩放到 scale 并把中心移到 center（父视图坐标）的变换，不依赖 layer 的锚点设置。
    private func layerTransform(_ v: NSView, scale s: CGFloat, center c: NSPoint) -> CATransform3D {
        let l = v.layer!
        let ax = v.frame.minX + l.anchorPoint.x * v.frame.width, ay = v.frame.minY + l.anchorPoint.y * v.frame.height
        let dx = (c.x - ax) - s * (v.frame.midX - ax), dy = (c.y - ay) - s * (v.frame.midY - ay)
        return CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), s, s, 1)
    }

    private func commitFolderTitle() {
        guard let id = openFolder, let f = model.layout.folder(id) else { return }
        let n = folderTitle.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != f.name else { folderTitle.stringValue = f.name; return }
        var l = model.layout
        l.updateFolder(id) { $0.name = n }
        model.commit(l)
    }

    // MARK: 首次引导

    /// 盖在启动器上的卡片（欢迎页、设置）。同一时间只有一个。
    public private(set) var overlay: (NSView & LauncherOverlay)?
    public var onboarding: OnboardingView? { overlay as? OnboardingView }
    public var settings: SettingsView? { overlay as? SettingsView }

    /// 卡片出现 / 消失（菜单栏那一条要跟着压暗）
    public var onOverlayChange: ((Bool) -> Void)?

    public func startOverlay(_ o: NSView & LauncherOverlay) {
        overlay?.removeFromSuperview()
        overlay = o
        addSubview(o)
        needsLayout = true
        focusSearch()
        onOverlayChange?(true)
    }
    public func endOverlay() {
        overlay?.removeFromSuperview()
        overlay = nil
        focusSearch()
        onOverlayChange?(false)
    }

    /// 点在菜单栏那一条上：和点空白处一样
    public func clickBlank() {
        guard overlay == nil, drag == nil else { return }
        if openFolder != nil { closeFolder(animated: true) } else { onClose?() }
    }
    /// 卡片打开期间焦点在本视图：回车、Esc 都关掉卡片，其他键忽略。
    public override func keyDown(with e: NSEvent) {
        guard let o = overlay else { super.keyDown(with: e); return }
        switch e.keyCode {
        case 36, 76, 53: o.finish()
        default: break
        }
    }

    // MARK: 键盘

    public func controlTextDidChange(_ n: Notification) {
        guard n.object as? NSTextField === searchField else { return }
        if openFolder != nil { closeFolder(animated: false) }
        refreshSearch(keepSelection: false)
    }

    public func controlTextDidEndEditing(_ n: Notification) {
        if n.object as? NSTextField === folderTitle { commitFolderTitle() }
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if textView.hasMarkedText() { return false } // 输入法组词中，⏎ 和 Esc 归输入法
        if control === folderTitle {
            switch sel {
            case #selector(insertNewline(_:)): focusSearch(); return true
            case #selector(cancelOperation(_:)):
                folderTitle.stringValue = openFolder.flatMap { model.layout.folder($0)?.name } ?? ""
                focusSearch(); return true
            default: return false
            }
        }
        switch sel {
        case #selector(moveLeft(_:)): active.moveSelection(.left)
        case #selector(moveRight(_:)): active.moveSelection(.right)
        case #selector(moveUp(_:)): active.moveSelection(.up)
        case #selector(moveDown(_:)): active.moveSelection(.down)
        case #selector(moveToLeftEndOfLine(_:)), #selector(moveToBeginningOfLine(_:)): flip(-1)
        case #selector(moveToRightEndOfLine(_:)), #selector(moveToEndOfLine(_:)): flip(1)
        case #selector(insertNewline(_:)): if let t = active.selectedTile { activate(t) }
        case #selector(cancelOperation(_:)): escape()
        case #selector(insertTab(_:)), #selector(insertBacktab(_:)): break
        default: return false
        }
        return true
    }

    public override func cancelOperation(_ sender: Any?) { escape() }

    private func flip(_ d: Int) {
        active.selectedID = nil
        active.go(to: active.page + d, animated: true)
        if active === results { results.selectedID = results.pages[results.page].first?.id }
    }

    private func escape() {
        if drag != nil { cancelDrag(); return }
        if !query.isEmpty { searchField.stringValue = ""; refreshSearch(keepSelection: false) }
        else if openFolder != nil { closeFolder(animated: true) }
        else { onClose?() }
    }

    // MARK: 鼠标

    private enum Press { case tile(TileView, GridView), blank, dot }
    private var press: Press?
    private var pressPoint = NSPoint.zero, lastPoint = NSPoint.zero, lastDX: CGFloat = 0
    private var swipeGrid: GridView?

    /// 放弃当前的按下，图标恢复原样。
    private func clearPress() {
        if case .tile(let t, _)? = press { t.pressed = false }
        press = nil
    }

    public override func scrollWheel(with e: NSEvent) { if drag == nil, overlay == nil { active.handleScroll(e) } }

    public override func mouseDown(with e: NSEvent) {
        guard overlay == nil else { return }
        if e.modifierFlags.contains(.control) { rightMouseDown(with: e); return }
        let p = convert(e.locationInWindow, from: nil)
        if window?.firstResponder !== searchField.currentEditor() { focusSearch() }
        pressPoint = p; lastPoint = p; lastDX = 0; swipeGrid = nil
        finishSettling()
        if let f = moreFrame, f.contains(p) { press = nil; showMore(); return }
        let dotHit = openFolder != nil ? folderDots.pick(at: folderPanel.convert(p, from: self)) : dots.pick(at: p)
        if dotHit { press = .dot; return }
        if let t = active.tile(at: active.convert(p, from: self)) {
            t.pressed = true
            press = .tile(t, active)
        } else { press = .blank }
    }

    public override func mouseDragged(with e: NSEvent) {
        guard overlay == nil else { return }
        let p = convert(e.locationInWindow, from: nil)
        defer { lastPoint = p }
        if let d = drag {
            // 文件夹开着时先离开文件夹，再管程序坞：往下拖进程序坞附近立即收起，其他方向照旧停一下再收
            if d.folder != nil, dockProgress(p) > 0, panelDistance(p) > 0 { leaveFolder() }
            updateDrag(p)
            if !d.isFolder, d.folder == nil, dockProgress(p) > 0, inDock(iconRect(d)) { handToDock(d, e) }
            return
        }
        if let g = swipeGrid { lastDX = p.x - lastPoint.x; g.swipe(by: lastDX); return }
        guard hypot(p.x - pressPoint.x, p.y - pressPoint.y) > 5 else { return }
        switch press {
        case .tile(let t, let g):
            t.pressed = false
            press = nil
            if g !== results { beginDrag(t, in: g, at: p) } // 搜索结果不能重排
        case .blank:
            swipeGrid = active
            active.beginSwipe()
            active.swipe(by: p.x - pressPoint.x)
        default: break
        }
    }

    public override func mouseUp(with e: NSEvent) {
        guard overlay == nil else { return }
        let p = convert(e.locationInWindow, from: nil)
        let was = press
        press = nil
        if drag != nil { updateDrag(p, dropping: true); endDrag(); return }
        if let g = swipeGrid { swipeGrid = nil; g.endSwipe(velocity: lastDX); return }
        switch was {
        case .tile(let t, let g):
            t.pressed = false
            if g === active, g.tile(at: g.convert(p, from: self)) === t { activate(t.tile) }
        case .blank:
            if openFolder != nil { if !folderPanel.frame.contains(p) { closeFolder(animated: true) } }
            else if !searchBox.frame.contains(p) { onClose?() }
        default: break
        }
    }

    // MARK: 右键菜单

    public override func rightMouseDown(with e: NSEvent) {
        clearPress()
        let p = convert(e.locationInWindow, from: nil)
        guard drag == nil, overlay == nil, let m = contextMenu(at: p) else { return }
        openMenu = m; defer { openMenu = nil }
        m.popUp(positioning: nil, at: p, in: self)
    }

    /// 退出搜索，翻到 App 所在的页（在文件夹里就展开文件夹）并选中它。
    public func locate(_ id: UUID) {
        closeFolder(animated: false)
        searchField.stringValue = ""
        refreshSearch(keepSelection: false)
        focusSearch()
        let folder = model.layout.folder(containing: id)
        let top = folder?.id ?? id
        guard let p = model.layout.pages.firstIndex(where: { $0.contains { $0.id == top } }) else { return }
        grid.go(to: p, animated: true)
        if folder != nil {
            open(folder: top)
            if let fp = folderGrid.pages.firstIndex(where: { $0.contains { $0.id == id } }) { folderGrid.go(to: fp, animated: false) }
            folderGrid.selectedID = id
        } else { grid.selectedID = id }
    }

    /// 展开文件夹、拖图标时不显示，免得干扰。
    private func updateMore() {
        more.isHidden = openFolder != nil || drag != nil
        if more.isHidden { more.hover(false) }
    }
    public var moreFrame: NSRect? { more.isHidden ? nil : more.frame }
    /// 弹出菜单的方式，自检时替换（真正弹出会阻塞）
    public var presentMenu: ((NSMenu, NSPoint) -> Void)?

    /// 正弹着的「⋯」或右键菜单。启动器收起时一起关掉，否则菜单会留在桌面上。
    private weak var openMenu: NSMenu?
    public func closeMenus() { openMenu?.cancelTrackingWithoutAnimation() }

    private func showMore() {
        guard let m = moreMenu?() else { return }
        let at = NSPoint(x: more.frame.maxX - m.size.width, y: more.frame.maxY + 6) // 右对齐，不超出屏幕
        if let presentMenu { presentMenu(m, at) } else {
            openMenu = m; defer { openMenu = nil }
            m.popUp(positioning: nil, at: at, in: self)
            more.hover(false) // 菜单期间收不到鼠标移出
        }
    }

    /// 空白处没有菜单。
    public func contextMenu(at p: NSPoint) -> NSMenu? {
        guard let t = active.tile(at: active.convert(p, from: self))?.tile else { return nil }
        let m = NSMenu()
        m.autoenablesItems = false
        m.addItem(ActionItem(L("打开")) { [weak self] in self?.activate(t) })
        if t.isFolder {
            m.addItem(ActionItem(L("重命名")) { [weak self] in
                guard let self else { return }
                open(folder: t.id)
                editTitle()
            })
            return m
        }
        m.addItem(ActionItem(L("在访达中显示")) { [weak self] in
            if let a = self?.model.resolved[t.id] { self?.onReveal?(a) }
        })
        m.addItem(.separator())
        let hidden = model.layout.allRefs.first { $0.id == t.id }?.isHidden == true
        m.addItem(ActionItem(hidden ? L("添加到主屏幕") : L("从主屏幕移除")) { [weak self] in
            self?.model.setHidden(t.id, !hidden)
            if hidden { self?.locate(t.id) }
        })
        if let app = model.resolved[t.id], Trash.canTrash(app) {
            m.addItem(ActionItem(L("移到废纸篓")) { [weak self] in self?.onTrash?(app) })
        }
        return m
    }

    // MARK: 拖拽

    private final class Drag {
        let id: UUID, isFolder: Bool, ghost: TileView, grab: NSPoint
        var base: Layout           // 预览都从它推算，避免反复挪动累积误差
        var working: Layout
        var folder: UUID?          // 仍在文件夹里时非 nil
        var target: GridView.Drop?
        var pending: GridView.Drop?
        var pendingPage = -1
        var dwell: Timer?
        var edge: Timer?, edgeDir = 0
        var leave: Timer?
        var spring: Timer?
        var baseIcon: CGFloat = 0, scale: CGFloat = 1 // 靠近程序坞时缩小
        var custom = false          // transform 由 scaleGhost 接管（不再是 lift 的动画）
        var pivot = NSPoint.zero    // 缩放中心：光标
        var held = false            // 朝程序坞去：不参与排位，其他图标回原处，原位置空着
        var startPage = 0
        var approach: CGFloat?      // 停在文件夹上展开时光标离面板多远；进过面板后为 nil
        init(id: UUID, isFolder: Bool, ghost: TileView, grab: NSPoint, layout: Layout, folder: UUID?) {
            self.id = id; self.isFolder = isFolder; self.ghost = ghost; self.grab = grab
            base = layout; working = layout; self.folder = folder
        }
        func stop() { dwell?.invalidate(); edge?.invalidate(); leave?.invalidate(); spring?.invalidate() }
        /// 换了场景（进出文件夹、朝程序坞去）：计时和落点都重新来
        func reset() { stop(); edge = nil; edgeDir = 0; leave = nil; pending = nil; target = nil }
    }
    private var drag: Drag? { didSet { updateMore() } }
    public var isDragging: Bool { drag != nil }

    private func timer(_ t: TimeInterval, repeats: Bool = false, _ f: @escaping () -> Void) -> Timer {
        let t = Timer(timeInterval: t, repeats: repeats) { _ in f() }
        RunLoop.main.add(t, forMode: .common) // 拖拽时 run loop 在 eventTracking 模式
        return t
    }

    private func beginDrag(_ t: TileView, in g: GridView, at p: NSPoint) {
        guard let f = g.frameOfTile(t.tile.id, in: self) else { return }
        let ghost = TileView(t.tile)
        ghost.layoutTile(frame: f, iconSize: t.iconSize)
        ghost.alphaValue = 0.9
        addSubview(ghost)
        ghost.lift()
        let d = Drag(id: t.tile.id, isFolder: t.tile.isFolder, ghost: ghost,
                     grab: NSPoint(x: pressPoint.x - f.minX, y: pressPoint.y - f.minY),
                     layout: model.layout, folder: g === folderGrid ? openFolder : nil)
        d.baseIcon = t.iconSize
        d.startPage = grid.page
        drag = d
        g.selectedID = nil
        g.hiddenID = d.id
        if d.folder == nil { addTrailingPage(d) }
        updateDrag(p)
    }

    /// 末尾备一个空白页，允许拖出新页。
    private func addTrailingPage(_ d: Drag) {
        // 途中进出过文件夹的话，末尾可能已经有空白页
        if d.base.pages.last?.contains(where: { Layout.isVisible($0, model.present) }) != false { d.base.pages.append([]) }
        d.working = d.base
        grid.setPages(model.tiles(d.working), animated: false)
    }

    /// 光标在文件夹面板外多远，在里面为 0
    private func panelDistance(_ p: NSPoint) -> CGFloat {
        let f = folderPanel.frame.insetBy(dx: -10, dy: -10)
        return hypot(max(f.minX - p.x, 0, p.x - f.maxX), max(f.minY - p.y, 0, p.y - f.maxY))
    }

    /// dropping：松手时的最后一次，停在屏幕边缘也要算出落点。
    private func updateDrag(_ p: NSPoint, dropping: Bool = false) {
        guard let d = drag else { return }
        d.ghost.setFrameOrigin(NSPoint(x: p.x - d.grab.x, y: p.y - d.grab.y))
        let t = d.isFolder || d.folder != nil ? 0 : dockProgress(p)
        scaleGhost(d, p, t)
        // 程序坞在侧边时，往那边拖也可能是要翻页：翻过页就按正常拖拽算落点
        let sideDock = dockInsets.bottom == 0
        hold(d, t > 0 && !(sideDock && grid.page != d.startPage))
        if d.folder != nil {
            let far = panelDistance(p)
            if far > 0 {
                setPending(d, nil)
                // 停在文件夹上展开的，光标本来就可能在面板外：没有明显走远就不收起，这时松手放进文件夹
                if let a = d.approach, far <= a + 40 { d.leave?.invalidate(); d.leave = nil }
                else if d.leave == nil { d.leave = timer(0.35) { [weak self] in self?.leaveFolder() } }
                return
            }
            d.approach = nil
            d.leave?.invalidate(); d.leave = nil
        }
        let g = d.folder == nil ? grid : folderGrid
        // 停在屏幕（或文件夹）边缘翻页。有程序坞的那一侧放宽到整条留白，否则图标先碰到程序坞，翻不了页
        let f = g.convert(g.bounds, to: self)
        let left = g === grid && dockInsets.left > 0 ? g.contentInset : 36, right = g === grid && dockInsets.right > 0 ? g.contentInset : 36
        let dir = d.held && !sideDock ? 0 : p.x < f.minX + left ? -1 : p.x > f.maxX - right ? 1 : 0
        if dir != d.edgeDir {
            d.edgeDir = dir
            d.edge?.invalidate(); d.edge = nil
            if dir != 0 { d.edge = timer(0.7, repeats: true) { [weak self, weak g] in
                guard let self, let g else { return }
                self.setPending(d, nil)
                g.go(to: g.page + dir, animated: true)
            } }
        }
        if d.held { return } // 朝程序坞去时不算落点：底下的空白会被算成最后一排，App 会被挪走
        if dir != 0, !dropping { setPending(d, nil); return }
        let local = g.convert(NSPoint(x: d.ghost.frame.midX, y: d.ghost.frame.minY + d.ghost.iconFrame.midY), from: self)
        setPending(d, g.drop(at: local, dragged: d.id, canMerge: !d.isFolder && d.folder == nil))
    }

    /// 位置稳定一小段时间才让位，否则图标会在光标下来回跳。
    private func setPending(_ d: Drag, _ t: GridView.Drop?) {
        let g = d.folder == nil ? grid : folderGrid
        guard t != d.pending || g.page != d.pendingPage else { return }
        d.pending = t; d.pendingPage = g.page
        d.dwell?.invalidate()
        d.spring?.invalidate()
        if d.target != t { highlightMerge(nil); d.target = nil }
        guard let t else { return }
        d.dwell = timer(0.12) { [weak self] in self?.apply(t, d) }
    }

    private func apply(_ t: GridView.Drop, _ d: Drag) {
        guard drag === d else { return }
        d.target = t
        switch t {
        case .onto(let id):
            highlightMerge(id)
            if d.base.folder(id) != nil { d.spring = timer(0.6) { [weak self] in self?.enterFolder(id, d) } }
        case .slot(let s):
            d.working = d.base
            if let fid = d.folder {
                d.working.moveInFolder(fid, app: d.id, slot: s + folderGrid.page * Layout.folderCapacity, present: model.present)
                if let f = d.working.folder(fid) { folderGrid.setPages(folderTiles(f), animated: true) }
            } else {
                d.working.move(d.id, page: rawPage(grid.page, d), slot: s, present: model.present)
                grid.setPages(model.tiles(d.working), animated: true)
            }
        }
    }

    // normalize 后每页都有可见项，再加末尾空白页，显示页和数据页一一对应
    private func rawPage(_ p: Int, _ d: Drag) -> Int { min(p, d.base.pages.count - 1) }

    private func highlightMerge(_ id: UUID?) { for (k, v) in grid.views { v.mergeTarget = k == id } }

    /// 拖着 App 停在文件夹上：展开，接着在里面挑位置。
    private func enterFolder(_ fid: UUID, _ d: Drag) {
        guard drag === d, d.folder == nil, d.target == .onto(fid) else { return }
        d.reset()
        highlightMerge(nil)
        d.base.merge(d.id, onto: fid)
        d.working = d.base
        d.folder = fid
        grid.setPages(model.tiles(d.working), animated: true)
        open(folder: fid, in: d.working)
        folderGrid.hiddenID = d.id
        d.approach = panelDistance(lastPoint)
        updateDrag(lastPoint)
    }

    /// 拖出文件夹：关闭文件夹，App 落到主网格当前页继续拖。
    private func leaveFolder() {
        guard let d = drag, let fid = d.folder else { return }
        d.reset()
        d.folder = nil
        closeFolder(animated: true)
        var b = d.base
        // 文件夹被拖空时，同一页可能暂时没有可见项，保留该页直到松手再整理
        b.extract(d.id, from: fid, page: grid.page, slot: Layout.capacity, present: model.present)
        d.base = b
        grid.hiddenID = d.id
        addTrailingPage(d)
        updateDrag(lastPoint)
    }

    private func endDrag() {
        guard let d = drag else { return }
        // 朝程序坞拖、没碰到就松手：和碰到程序坞没放进去一样，回到原处（可能是文件夹里），布局不变
        if d.held { cancelDrag(); return }
        d.dwell?.fire() // 松手时还没到让位时间，也按最后的落点算
        d.stop()
        var result = d.working
        var created = false, merged: UUID?, into: NSRect?
        if case .onto(let t)? = d.target, d.folder == nil {
            result = d.base
            into = base.frameOfTile(t, in: self)
            created = result.folder(t) == nil
            merged = result.merge(d.id, onto: t, newName: model.folderName(target: t, dragged: d.id))
        }
        // 原来所在的文件夹只剩一个 App 时解散。松手才解散，途中反悔拖回去还是原来的文件夹
        if let source = model.layout.folder(containing: d.id) { result.dissolveIfSingle(source.id, present: model.present) }
        drag = nil
        press = nil
        highlightMerge(nil)
        model.commit(result)
        settle(d, into: into)
        if created, let merged { // 新建的文件夹直接展开，光标在名字上
            open(folder: merged)
            editTitle()
        }
    }

    private func cancelDrag() {
        guard let d = drag else { return }
        d.stop()
        drag = nil
        press = nil
        highlightMerge(nil)
        reload(animated: true)
        // 文件夹已经收起：飞回文件夹图标
        settle(d, into: openFolder == nil ? homeFolderFrame(d.id) : nil)
    }

    /// App 所在文件夹在主网格上的位置；不在文件夹里时为 nil
    private func homeFolderFrame(_ id: UUID) -> NSRect? {
        model.layout.folder(containing: id).flatMap { grid.frameOfTile($0.id, in: self) }
    }

    // MARK: 拖到程序坞

    /// 程序坞所在的各条边：光标到边线的距离，以及开始缩小的范围（网格外侧的空白，不能盖到图标上，否则拖到最后一排不会让位）
    private func dockEdges(_ p: NSPoint) -> [(dist: CGFloat, zone: CGFloat)] {
        let w = bounds.width, h = bounds.height, i = dockInsets
        let below = h - i.bottom - (grid.frame.minY + grid.lastLabelBottom) // 最后一排名字到程序坞顶边
        let side = grid.contentInset                                          // 网格左右留白
        var es: [(CGFloat, CGFloat)] = []
        if i.bottom > 0 { es.append((h - i.bottom - p.y, below)) }
        if i.left > 0 { es.append((p.x - i.left, side)) }
        if i.right > 0 { es.append((w - i.right - p.x, side)) }
        if es.isEmpty {
            switch hiddenDockEdge {
            case .minX?: es = [(p.x, side)]
            case .maxX?: es = [(w - p.x, side)]
            default: break
            }
        }
        return es
    }

    /// 程序坞图标的大小（系统设置里「大小」滑块），由 AppController 读好传进来
    public var dockTileSize: CGFloat = 48

    /// 离程序坞多近：0 = 还远，1 = 已经贴上。光标离开网格、进到网格和程序坞之间的空白后开始变化
    private func dockProgress(_ p: NSPoint) -> CGFloat {
        let near = dockTileSize * 0.6
        return dockEdges(p).map { e in
            let zone = min(160, max(near + 24, e.zone))
            return max(0, min(1, (zone - e.dist) / (zone - near)))
        }.max() ?? 0
    }

    /// 靠近程序坞时的缩小比例：远时 1，贴上时正好是程序坞图标的大小
    private func dockScale(_ icon: CGFloat, _ t: CGFloat) -> CGFloat { 1 + (min(1, dockTileSize / (1.1 * icon)) - 1) * t }

    /// 拿起时放大 1.1（TileView.lift，以图标中心为准）；靠近程序坞再按 k 缩小（以光标为准，图标始终在光标下）。
    /// 只改 layer 的 transform，不重新排版。AppKit 移动视图时会把 transform 重置，所以每次移动后都要重新设。
    private func scaleGhost(_ d: Drag, _ p: NSPoint, _ t: CGFloat) {
        guard d.baseIcon > 0, let l = d.ghost.layer else { return }
        let k = dockScale(d.baseIcon, t)
        guard d.custom || k != 1 else { return } // 还没靠近过程序坞：保留 lift 的动画
        d.scale = k; d.pivot = p
        let v = d.ghost, ax = v.frame.minX + l.anchorPoint.x * v.frame.width, ay = v.frame.minY + l.anchorPoint.y * v.frame.height
        let c = NSPoint(x: v.frame.midX - ax, y: v.frame.minY + v.iconFrame.midY - ay)   // 图标中心（相对锚点）
        let q = NSPoint(x: p.x - ax, y: p.y - ay)                                        // 光标（相对锚点）
        let tx = (1 - k) * q.x - 0.1 * k * c.x, ty = (1 - k) * q.y - 0.1 * k * c.y
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if !d.custom { l.removeAnimation(forKey: "scale"); d.custom = true }
        l.transform = CATransform3DScale(CATransform3DMakeTranslation(tx, ty, 0), 1.1 * k, 1.1 * k, 1)
        CATransaction.commit()
    }

    /// 朝程序坞去时：撤掉排位预览，其他图标回原处，原来的格子仍空着。离开后回到正常拖拽排位
    private func hold(_ d: Drag, _ on: Bool) {
        guard on != d.held else { return }
        d.held = on
        guard on else { return }
        d.reset()
        highlightMerge(nil)
        d.working = d.base
        grid.setPages(model.tiles(d.base), animated: true)
    }

    /// 被拖图标（不含名字）在本视图里的位置
    private func iconRect(_ d: Drag) -> NSRect {
        let icon = d.ghost.iconFrame, g = d.ghost.frame
        let r = NSRect(x: g.minX + icon.minX, y: g.minY + icon.minY, width: icon.width, height: icon.height)
        guard d.custom else { return r }
        // 看得见的位置：先以图标中心放大 1.1，再以光标为中心缩放 k
        let s = 1.1 * d.scale, p = d.pivot
        let cx = p.x + d.scale * (r.midX - p.x), cy = p.y + d.scale * (r.midY - p.y)
        return NSRect(x: cx - r.width * s / 2, y: cy - r.height * s / 2, width: r.width * s, height: r.height * s)
    }

    /// 图标是否碰到了程序坞。启动器在程序坞下面，等光标进去再交接，图标会先钻到程序坞底下，所以按图标的边算。
    /// 程序坞自动隐藏时 dockInsets 为 0，按光标贴到屏幕边缘算（贴边程序坞才会弹出来）
    private func inDock(_ r: NSRect) -> Bool {
        let w = bounds.width, h = bounds.height, i = dockInsets
        if i.bottom > 0 || i.left > 0 || i.right > 0 {
            return (i.bottom > 0 && r.maxY > h - i.bottom) || (i.left > 0 && r.minX < i.left) || (i.right > 0 && r.maxX > w - i.right)
        }
        let p = lastPoint
        switch hiddenDockEdge {
        case .minX?: return p.x < 2
        case .maxX?: return p.x > w - 2
        default: return false // 程序坞不在这块屏幕上
        }
    }

    /// 进入程序坞区域：结束启动器内部的拖拽（图标回原位，布局不变），改成系统拖拽，带上 App 的文件地址，
    /// 由程序坞自己决定放不放。和旧启动台一样，图标不从启动器里移走。
    private func handToDock(_ d: Drag, _ e: NSEvent) {
        guard let path = d.ghost.tile.paths.first else { return }
        let rect = iconRect(d)
        cancelDrag()
        finishSettling() // 收起替身，系统的拖拽图像接着出现在光标下
        // 系统拖拽期间原位置继续空着，结束后再还回去（draggingSession(_:endedAt:operation:)）
        grid.hiddenID = d.id
        let image = NSWorkspace.shared.icon(forFile: path)
        let p = convert(e.locationInWindow, from: nil)
        dockDrag = DockDrag(tile: d.ghost.tile, icon: d.baseIcon, image: image,
                            grab: NSPoint(x: (p.x - rect.minX) / rect.width, y: (p.y - rect.minY) / rect.height))
        image.size = rect.size
        let item = NSDraggingItem(pasteboardWriter: URL(fileURLWithPath: path) as NSURL)
        item.setDraggingFrame(rect, contents: image)
        let s = beginDraggingSession(with: [item], event: e, source: self)
        s.animatesToStartingPositionsOnCancelOrFail = false
    }

    public func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation {
        // 不给 .copy / .generic：越过程序坞放到访达或桌面时，会复制（甚至移动）整个 App。.link 最多生成替身；.delete：程序坞的废纸篓
        c == .outsideApplication ? [.link, .delete] : []
    }

    private struct DockDrag {
        let tile: Tile, icon: CGFloat, image: NSImage
        let grab: NSPoint // 光标在图标里的相对位置（0～1）
    }
    private var dockDrag: DockDrag?

    /// 交给系统以后继续跟着离程序坞的远近缩放：往回拖会变大，靠近又变小
    public func draggingSession(_ s: NSDraggingSession, movedTo sp: NSPoint) {
        guard let dd = dockDrag, let w = window else { return }
        let p = convert(w.convertPoint(fromScreen: sp), from: nil)
        let size = dd.icon * 1.1 * dockScale(dd.icon, dockProgress(p))
        let rect = NSRect(x: p.x - dd.grab.x * size, y: p.y - dd.grab.y * size, width: size, height: size)
        s.enumerateDraggingItems(options: [], for: self, classes: [NSURL.self], searchOptions: [:]) { item, _, _ in
            item.setDraggingFrame(rect, contents: dd.image)
        }
    }

    /// 系统拖拽结束。放进了程序坞：原位置直接显示；没放进去：图标从松手处飞回原位置，原来在文件夹里的飞进文件夹图标
    public func draggingSession(_ s: NSDraggingSession, endedAt sp: NSPoint, operation op: NSDragOperation) {
        guard let dd = dockDrag else { return }
        dockDrag = nil
        let id = dd.tile.id
        // 放到了程序坞的废纸篓：废纸篓只回报「删除」，由拖拽来源自己删。走和右键「移到废纸篓」同一套流程（确认、运行中提示、权限）
        if op.contains(.delete) {
            grid.hiddenID = nil
            if let app = model.resolved[id], Trash.canTrash(app), FileManager.default.fileExists(atPath: app.path) {
                DispatchQueue.main.async { [weak self] in self?.onTrash?(app) }
            } else if let v = grid.views[id] { popIn(v) }
            return
        }
        let slot = grid.frameOfTile(id, in: self)
        guard op.isEmpty, drag == nil, let w = window, let to = slot ?? homeFolderFrame(id), bounds.intersects(to) else {
            grid.hiddenID = nil
            if !op.isEmpty, let v = grid.views[id] { popIn(v) } // 放进了程序坞：原位置的图标弹出来
            return
        }
        finishSettling()
        grid.hiddenID = slot == nil ? nil : id
        let p = convert(w.convertPoint(fromScreen: sp), from: nil)
        let ghost = TileView(dd.tile)
        let icon = grid.views.values.first?.iconSize ?? dd.icon
        ghost.layoutTile(frame: to, iconSize: icon)
        addSubview(ghost)
        ghost.layoutSubtreeIfNeeded()
        // 先摆到松手处（图标中心对准光标），再飞回去
        ghost.setFrameOrigin(NSPoint(x: p.x - to.width / 2, y: p.y - ghost.iconFrame.midY))
        Spring.move(ghost) { ghost.setFrameOrigin(to.origin) }
        let from = dd.icon * 1.1 * dockScale(dd.icon, dockProgress(p)) / icon // 和松手时看到的大小一致
        if slot == nil { ghost.shrinkAway(from: from) } else {
            Spring.scale(ghost, from: from, to: 1, about: NSPoint(x: to.midX, y: to.minY + ghost.iconFrame.midY))
        }
        settling = (ghost, timer(slot == nil ? 0.28 : 0.45) { [weak self] in self?.finishSettling() })
    }

    /// 图标在原位置重新出现：从小放大、淡入，略带回弹
    private func popIn(_ v: TileView) {
        guard let l = v.layer, !reduceMotion else { return }
        let f = v.frame
        Spring.scale(v, from: 0.6, to: 1, about: NSPoint(x: f.midX, y: f.minY + v.iconFrame.midY), opacity: (0, 1))
        // Spring.scale 的动画停在终点不移除；网格里的图标是常驻的，结束后清掉
        _ = timer(0.6) { [weak l] in l?.removeAnimation(forKey: "scale"); l?.removeAnimation(forKey: "fade") }
    }

    private var settling: (ghost: TileView, timer: Timer)?
    public var isSettling: Bool { settling != nil }

    /// 松手后：图标弹回自己的格子；放进文件夹则缩进文件夹图标里。
    private func settle(_ d: Drag, into folder: NSRect?) {
        finishSettling()
        // 靠近程序坞时缩小过（scaleGhost）：先换成等效的位置 + 缩放比例，弹回时从当前大小接着放大，不跳
        var from: CGFloat = 1.1
        if d.custom, let l = d.ghost.layer {
            let v = iconRect(d), icon = d.ghost.iconFrame
            from = v.width / icon.width
            CATransaction.begin(); CATransaction.setDisableActions(true)
            l.removeAllAnimations(); l.transform = CATransform3DIdentity
            d.ghost.setFrameOrigin(NSPoint(x: v.midX - icon.midX, y: v.midY - icon.midY))
            CATransaction.commit()
            d.scale = 1; d.custom = false
        }
        let g = active
        if folder == nil, let f = g.frameOfTile(d.id, in: self), bounds.intersects(f) {
            grid.hiddenID = g === grid ? d.id : nil
            folderGrid.hiddenID = g === folderGrid ? d.id : nil
            Spring.move(d.ghost) { d.ghost.layoutTile(frame: f, iconSize: g.views[d.id]?.iconSize ?? d.ghost.iconSize) }
            if from == 1.1 { d.ghost.drop() } else {
                Spring.scale(d.ghost, from: from, to: 1, about: NSPoint(x: f.midX, y: f.minY + d.ghost.iconFrame.midY))
            }
            settling = (d.ghost, timer(0.42) { [weak self] in self?.finishSettling() })
        } else {
            grid.hiddenID = nil; folderGrid.hiddenID = nil
            if let f = folder {
                Spring.move(d.ghost) { d.ghost.setFrameOrigin(NSPoint(x: f.midX - d.ghost.frame.width / 2, y: f.midY - d.ghost.frame.height / 2)) }
            }
            d.ghost.shrinkAway(from: from)
            settling = (d.ghost, timer(0.28) { [weak self] in self?.finishSettling() })
        }
    }

    private func finishSettling() {
        guard let s = settling else { return }
        settling = nil
        s.timer.invalidate()
        s.ghost.removeFromSuperview()
        if drag == nil { grid.hiddenID = nil; folderGrid.hiddenID = nil }
    }

    // MARK: 出入场

    public func animate(showing: Bool, completion: (() -> Void)? = nil) {
        let g = CAAnimationGroup()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = showing ? 0 : 1; fade.toValue = showing ? 1 : 0
        g.animations = [fade]
        if !reduceMotion {
            let z = layerTransform(content, scale: 1.12, center: NSPoint(x: content.frame.midX, y: content.frame.midY))
            let m = CABasicAnimation(keyPath: "transform")
            m.fromValue = showing ? z : CATransform3DIdentity
            m.toValue = showing ? CATransform3DIdentity : z
            g.animations!.append(m)
        }
        g.duration = showing ? 0.24 : 0.18
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        content.layer!.add(g, forKey: "zoom")
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = g.duration
            window?.animator().alphaValue = showing ? 1 : 0
        }, completionHandler: completion)
    }

    // MARK: 自检用

    public func center(of id: UUID) -> NSPoint? {
        let g = active
        guard let f = g.frameOfTile(id, in: self), let v = g.views[id] else { return nil }
        return NSPoint(x: f.midX, y: f.minY + v.iconFrame.midY)
    }
    public var visibleTitles: [String] { active.pages.indices.contains(active.page) ? active.pages[active.page].map(\.title) : [] }
    public var currentPage: Int { active.page }
    public var pageCount: Int { active.pages.count }
    public var isFolderOpen: Bool { openFolder != nil }
    public var folderPanelFrame: NSRect { folderPanel.frame }
    public var folderPageSizes: [Int] { folderGrid.pages.map(\.count) }
    public var hasPressedTile: Bool { [grid, results, folderGrid].contains { $0.views.values.contains(where: \.pressed) } }
    public var selectedTitle: String? { active.selectedTile?.title }
}

public final class SearchTextField: NSTextField {
    public override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if let e = currentEditor() as? NSTextView { // 编辑器是共用的，要改回默认样式
            e.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
            e.insertionPointColor = .white
        }
        return ok
    }
}

public final class FolderTitleField: NSTextField {
    public override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if let e = currentEditor() as? NSTextView {
            e.selectedTextAttributes = [.backgroundColor: NSColor(srgbRed: 0.02, green: 0.25, blue: 0.62, alpha: 1), .foregroundColor: NSColor.white]
            e.insertionPointColor = .white
        }
        return ok
    }
}

/// 盖在启动器上的卡片：只有自己的控件接收点击，回车和 Esc 关掉它。
public protocol LauncherOverlay: AnyObject {
    func control(at p: NSPoint) -> NSView?
    func finish()
    func refresh()
}
