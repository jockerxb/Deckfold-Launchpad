import AppKit
import DeckfoldCore

/// 启动器右上角「⋯」、菜单栏图标，共用这一个菜单。不常用的设置都在「设置…」里。
public enum MainMenu {
    public struct Actions {
        public var showAll = {}, openSettings = {}, quit = {}
        public init() {}
    }
    /// 四指捏合、登录时打开都在「设置…」里（设一次就不再动，和快捷键、触发角放一起）。
    public static func build(hasRemoved: Bool, _ a: Actions) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        func add(_ title: String, _ run: @escaping () -> Void) { m.addItem(ActionItem(title, run)) }
        if hasRemoved {
            add(L("显示已移除的 App"), a.showAll)
            m.addItem(.separator())
        }
        add(L("设置…"), a.openSettings)
        add(L("退出"), a.quit)
        return m
    }
}
