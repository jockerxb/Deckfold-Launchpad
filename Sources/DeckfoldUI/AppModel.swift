import AppKit
import DeckfoldCore

public final class AppModel {
    public private(set) var layout: Layout
    public private(set) var resolved: [UUID: InstalledApp] = [:]
    /// 要显示的：已安装且没被隐藏
    public var present: Set<UUID> { Set(layout.allRefs.filter { isShown($0) }.map(\.id)) }
    func isShown(_ r: AppRef) -> Bool { resolved[r.id] != nil && !r.isHidden }
    /// 已隐藏且仍安装着的，按名称排序
    public var hiddenApps: [AppRef] {
        layout.allRefs.filter { $0.isHidden && resolved[$0.id] != nil }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    /// 隐藏只是不显示，位置保留，取消后回到原处。
    public func setHidden(_ id: UUID, _ hidden: Bool) {
        var l = layout
        l.updateRefs { if $0.id == id { $0.hidden = hidden ? true : nil } }
        commit(l)
    }
    /// 全部加回原位，返回加回来的 App。
    @discardableResult
    public func showAllHidden() -> [UUID] {
        let ids = hiddenApps.map(\.id)
        var l = layout
        l.updateRefs { if ids.contains($0.id) { $0.hidden = nil } }
        commit(l)
        return ids
    }
    func folderName(target: UUID, dragged: UUID) -> String {
        FolderName.suggest(target: resolved[target], dragged: resolved[dragged])
    }
    public var onChange: (() -> Void)?
    public var onError: ((String) -> Void)?
    let store: Store?

    public init(layout: Layout = Layout(), installed: [InstalledApp] = [], store: Store? = nil) {
        self.layout = layout; self.store = store
        if !installed.isEmpty { resolved = reconcile(&self.layout, installed: installed) }
    }

    /// 提交新布局并保存。
    public func commit(_ new: Layout) {
        layout = new
        layout.normalize(present)
        save()
        onChange?()
    }

    /// markNew：已有的布局里多出来的 App 算新装（Deckfold 没运行时装的）
    public func replace(_ new: Layout, installed: [InstalledApp], markNew: Bool = false) {
        layout = new
        resolved = reconcile(&layout, installed: installed, markNew: markNew)
        save()
        onChange?()
    }

    public func rescanned(_ installed: [InstalledApp]) {
        guard !installed.isEmpty else { return } // 扫描失败不动现有布局
        let (l, r) = (layout, resolved)
        resolved = reconcile(&layout, installed: installed, markNew: true)
        guard layout != l || resolved != r else { return }
        save()
        onChange?()
    }

    /// 打开过了（不管从哪里打开），去掉小蓝点。
    public func opened(path: String) {
        var changed = false
        layout.updateRefs { r in
            if r.isUnopened, r.path == path { r.unopened = nil; changed = true }
        }
        guard changed else { return }
        save()
        onChange?()
    }

    func save() {
        do { try store?.save(layout) } catch { onError?(L("布局保存失败：%@", error.localizedDescription)) }
    }

    func tiles(_ l: Layout) -> [[Tile]] { l.pages.map { $0.compactMap(tile) } }
    func tile(_ item: Item) -> Tile? {
        switch item {
        case .app(let a): return shown(a)
        case .folder(let f):
            let apps = f.apps.filter(isShown).compactMap { resolved[$0.id] }
            guard !apps.isEmpty else { return nil }
            return Tile(id: f.id, title: f.name, paths: apps.prefix(9).map(\.path), isFolder: true,
                        stamps: apps.prefix(9).map(\.stamp))
        }
    }
    func shown(_ a: AppRef) -> Tile? { a.isHidden ? nil : tile(a) }
    /// 不管隐藏与否：搜索也能找到隐藏的 App
    func tile(_ a: AppRef) -> Tile? {
        resolved[a.id].map { Tile(id: a.id, title: $0.name, paths: [$0.path], isFolder: false, stamps: [$0.stamp], isNew: a.isUnopened) }
    }
    func chunk(_ t: [Tile], by n: Int = Layout.capacity) -> [[Tile]] {
        t.isEmpty ? [[]] : stride(from: 0, to: t.count, by: n).map { Array(t[$0..<min($0 + n, t.count)]) }
    }
    func search(_ q: String) -> [Tile] {
        Search.run(q, in: layout.allRefs.compactMap { r in resolved[r.id].map { (r, $0) } }).compactMap(tile)
    }
}
