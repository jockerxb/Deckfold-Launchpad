import Foundation

public struct AppRef: Codable, Equatable {
    public var id: UUID
    public var bundleID: String?
    public var path: String
    public var name: String
    /// 用户隐藏的。可选类型：旧的 layout.json 没有这个字段也能读
    public var hidden: Bool?
    public var isHidden: Bool { hidden == true }
    /// 新装、还没打开过：名字前显示小蓝点。同样是可选类型
    public var unopened: Bool?
    public var isUnopened: Bool { unopened == true }
    /// 上次看到的「添加日期」和版本号：日期变新、版本没变，就是重装
    public var added: Double?
    public var version: String?
    public init(id: UUID = UUID(), bundleID: String?, path: String, name: String) {
        self.id = id; self.bundleID = bundleID; self.path = path; self.name = name
    }
}

public struct Folder: Codable, Equatable {
    public var id: UUID
    public var name: String
    public var apps: [AppRef]
    public init(id: UUID = UUID(), name: String, apps: [AppRef]) {
        self.id = id; self.name = name; self.apps = apps
    }
}

public enum Item: Codable, Equatable {
    case app(AppRef)
    case folder(Folder)

    public var id: UUID {
        switch self {
        case .app(let a): return a.id
        case .folder(let f): return f.id
        }
    }

    private enum Key: String, CodingKey { case app, folder }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        if let a = try c.decodeIfPresent(AppRef.self, forKey: .app) { self = .app(a) }
        else { self = .folder(try c.decode(Folder.self, forKey: .folder)) }
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: Key.self)
        switch self {
        case .app(let a): try c.encode(a, forKey: .app)
        case .folder(let f): try c.encode(f, forKey: .folder)
        }
    }
}

/// 布局。已卸载的 App 仍留在数据里（只是不显示），所以涉及位置的操作都按“可见项”计数。
public struct Layout: Codable, Equatable {
    public static let columns = 7, rows = 5
    public static let capacity = columns * rows
    /// 文件夹每页最多 4 排：5 排太靠近程序坞
    public static let folderCapacity = columns * 4
    public static let currentVersion = 1

    public var version = Layout.currentVersion
    public var pages: [[Item]]
    public init(pages: [[Item]] = []) { self.pages = pages }

    public var allRefs: [AppRef] {
        pages.flatMap { $0 }.flatMap { item -> [AppRef] in
            switch item {
            case .app(let a): return [a]
            case .folder(let f): return f.apps
            }
        }
    }

    public func folder(_ id: UUID) -> Folder? {
        for case .folder(let f) in pages.joined() where f.id == id { return f }
        return nil
    }

    public static func isVisible(_ item: Item, _ present: Set<UUID>) -> Bool {
        switch item {
        case .app(let a): return present.contains(a.id)
        case .folder(let f): return f.apps.contains { present.contains($0.id) }
        }
    }

    public func visiblePages(_ present: Set<UUID>) -> [[Item]] {
        pages.map { $0.filter { Layout.isVisible($0, present) } }
    }

    // MARK: 修改

    public mutating func updateRefs(_ body: (inout AppRef) -> Void) {
        for p in pages.indices {
            for i in pages[p].indices {
                switch pages[p][i] {
                case .app(var a): body(&a); pages[p][i] = .app(a)
                case .folder(var f):
                    for k in f.apps.indices { body(&f.apps[k]) }
                    pages[p][i] = .folder(f)
                }
            }
        }
    }

    public mutating func updateFolder(_ id: UUID, _ body: (inout Folder) -> Void) {
        for p in pages.indices {
            for i in pages[p].indices {
                if case .folder(var f) = pages[p][i], f.id == id {
                    body(&f); pages[p][i] = .folder(f); return
                }
            }
        }
    }

    private mutating func removeTopLevel(_ id: UUID) -> Item? {
        for p in pages.indices {
            if let i = pages[p].firstIndex(where: { $0.id == id }) { return pages[p].remove(at: i) }
        }
        return nil
    }

    /// 插到第 page 页的第 slot 个可见位置之前；超出则放末尾。
    public mutating func insert(_ item: Item, page: Int, slot: Int, present: Set<UUID>) {
        while pages.count <= page { pages.append([]) }
        let visible = pages[page].indices.filter { Layout.isVisible(pages[page][$0], present) }
        let at = slot < visible.count ? visible[max(0, slot)] : pages[page].count
        pages[page].insert(item, at: at)
    }

    public mutating func move(_ id: UUID, page: Int, slot: Int, present: Set<UUID>) {
        guard let item = removeTopLevel(id) else { return }
        insert(item, page: page, slot: slot, present: present)
        cascade(present)
    }

    /// 把 App 拖到另一项上：目标是 App 则新建文件夹，是文件夹则追加。返回文件夹 id。
    @discardableResult
    public mutating func merge(_ id: UUID, onto target: UUID, newName: String = FolderName.fallback) -> UUID? {
        guard id != target else { return nil }
        guard case .app(let app)? = pages.joined().first(where: { $0.id == id }) else { return nil }
        guard pages.joined().contains(where: { $0.id == target }) else { return nil }
        _ = removeTopLevel(id)
        for p in pages.indices {
            guard let i = pages[p].firstIndex(where: { $0.id == target }) else { continue }
            switch pages[p][i] {
            case .folder(var f):
                f.apps.append(app); pages[p][i] = .folder(f); return f.id
            case .app(let other):
                let f = Folder(name: newName, apps: [other, app])
                pages[p][i] = .folder(f); return f.id
            }
        }
        return nil
    }

    public mutating func moveInFolder(_ folderID: UUID, app id: UUID, slot: Int, present: Set<UUID>) {
        updateFolder(folderID) { f in
            guard let from = f.apps.firstIndex(where: { $0.id == id }) else { return }
            let a = f.apps.remove(at: from)
            let visible = f.apps.indices.filter { present.contains(f.apps[$0].id) }
            f.apps.insert(a, at: slot < visible.count ? visible[max(0, slot)] : f.apps.count)
        }
    }

    /// 把 App 从文件夹取出放到页面上。空文件夹在这里移除。
    public mutating func extract(_ id: UUID, from folderID: UUID, page: Int, slot: Int, present: Set<UUID>) {
        var taken: AppRef?
        updateFolder(folderID) { f in
            if let i = f.apps.firstIndex(where: { $0.id == id }) { taken = f.apps.remove(at: i) }
        }
        guard let app = taken else { return }
        if folder(folderID)?.apps.isEmpty == true { _ = removeTopLevel(folderID) }
        insert(.app(app), page: page, slot: slot, present: present)
        cascade(present)
    }

    /// 拖出后只剩一个 App 的文件夹自动解散，剩下的放回文件夹所在位置。
    /// 隐藏的 App 也算成员；已卸载的不算，但记录会一并保留。
    public mutating func dissolveIfSingle(_ folderID: UUID, present: Set<UUID>) {
        for p in pages.indices {
            for i in pages[p].indices {
                guard case .folder(let f) = pages[p][i], f.id == folderID else { continue }
                guard f.apps.filter({ present.contains($0.id) || $0.isHidden }).count <= 1 else { return }
                pages[p].replaceSubrange(i...i, with: f.apps.map { .app($0) })
                return
            }
        }
    }

    public func folder(containing app: UUID) -> Folder? {
        for case .folder(let f) in pages.joined() where f.apps.contains(where: { $0.id == app }) { return f }
        return nil
    }

    /// 每页可见项超过容量时，把最后一个可见项挤到下一页开头。
    public mutating func cascade(_ present: Set<UUID>) {
        var p = 0
        while p < pages.count {
            while pages[p].lazy.filter({ Layout.isVisible($0, present) }).count > Layout.capacity,
                  let last = pages[p].lastIndex(where: { Layout.isVisible($0, present) }) {
                let item = pages[p].remove(at: last)
                if p + 1 == pages.count { pages.append([]) }
                pages[p + 1].insert(item, at: 0)
            }
            p += 1
        }
    }

    /// 整理：移除空文件夹、处理溢出、去掉没有可见项的页（其中的隐藏项并入前一页）。
    public mutating func normalize(_ present: Set<UUID>) {
        for p in pages.indices {
            pages[p].removeAll { if case .folder(let f) = $0 { return f.apps.isEmpty }; return false }
        }
        cascade(present)
        var result: [[Item]] = []
        var carry: [Item] = []
        for page in pages {
            if page.contains(where: { Layout.isVisible($0, present) }) {
                result.append(carry + page); carry = []
            } else if result.isEmpty { carry += page }
            else { result[result.count - 1] += page }
        }
        if !carry.isEmpty { result.append(carry) }
        pages = result
    }
}
