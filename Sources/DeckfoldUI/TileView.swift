import AppKit
import DeckfoldCore

struct Tile {
    var id: UUID
    var title: String
    var paths: [String]     // App 一个；文件夹为前 9 个
    var isFolder: Bool
    var stamps: [Double]
    var isNew = false       // 新装、还没打开过
}

/// 单个图标。鼠标事件统一由 LauncherView 处理，自己不接收。
final class TileView: NSView {
    private(set) var tile: Tile
    private let plate = CALayer()
    private let highlight = CALayer()
    private var icons: [CALayer] = []
    private let label = NSTextField(labelWithString: "")
    private(set) var iconSize: CGFloat = 96
    var onPress: (() -> Void)?

    override var isFlipped: Bool { true }

    init(_ tile: Tile) {
        self.tile = tile
        super.init(frame: .zero)
        wantsLayer = true
        layer!.masksToBounds = false
        highlight.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        highlight.isHidden = true
        plate.backgroundColor = NSColor.white.withAlphaComponent(0.25).cgColor
        layer!.addSublayer(highlight)
        layer!.addSublayer(plate)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.6); sh.shadowBlurRadius = 3; sh.shadowOffset = NSSize(width: 0, height: -1)
        label.shadow = sh
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        apply()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func accessibilityPerformPress() -> Bool { onPress?(); return onPress != nil }

    func update(_ t: Tile) {
        guard t.title != tile.title || t.paths != tile.paths || t.isFolder != tile.isFolder || t.stamps != tile.stamps || t.isNew != tile.isNew else { return }
        tile = t
        apply()
        needsLayout = true
    }

    private func apply() {
        setLabel()
        setAccessibilityLabel(tile.isFolder ? L("文件夹 %@", tile.title) : tile.title)
        plate.isHidden = !tile.isFolder
        icons.forEach { $0.removeFromSuperlayer() }
        icons = zip(tile.paths, tile.stamps).map { path, stamp in
            let l = CALayer()
            l.contentsGravity = .resizeAspect
            l.minificationFilter = .trilinear
            layer!.addSublayer(l)
            l.contents = IconCache.shared.icon(path, stamp: stamp) { [weak l] in l?.contents = $0 }
            return l
        }
    }

    var iconFrame: NSRect {
        NSRect(x: (bounds.width - iconSize) / 2, y: max(0, (bounds.height - iconSize - 26) / 2), width: iconSize, height: iconSize)
    }

    func layoutTile(frame f: NSRect, iconSize s: CGFloat) {
        frame = f; iconSize = s
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let f = iconFrame
        highlight.frame = f.insetBy(dx: -8, dy: -8); highlight.cornerRadius = iconSize * 0.24
        let p = f.insetBy(dx: iconSize * 0.07, dy: iconSize * 0.07)
        plate.frame = p; plate.cornerRadius = p.width * 0.225
        if tile.isFolder {
            let pad = p.width * 0.12, gap = p.width * 0.05, s = (p.width - 2 * pad - 2 * gap) / 3
            for (i, l) in icons.enumerated() {
                l.frame = NSRect(x: p.minX + pad + CGFloat(i % 3) * (s + gap),
                                 y: p.minY + pad + CGFloat(i / 3) * (s + gap), width: s, height: s)
            }
        } else { icons.first?.frame = f }
        CATransaction.commit()
        label.font = .systemFont(ofSize: iconSize < 70 ? 12 : 13, weight: .medium)
        setLabel()
        label.frame = NSRect(x: 2, y: f.maxY + 4, width: bounds.width - 4, height: 20)
    }

    /// 新装的 App 名字前加小蓝点（旧启动台的样式）
    private func setLabel() {
        guard tile.isNew else { label.stringValue = tile.title; return }
        let s = NSMutableAttributedString(string: "● ", attributes: [
            .foregroundColor: NSColor(red: 0.30, green: 0.64, blue: 1, alpha: 1),
            .font: NSFont.systemFont(ofSize: (label.font?.pointSize ?? 13) * 0.62),
            .baselineOffset: 1.5])
        s.append(NSAttributedString(string: tile.title, attributes: [.foregroundColor: label.textColor ?? .white, .font: label.font as Any]))
        let p = NSMutableParagraphStyle(); p.alignment = .center; p.lineBreakMode = .byTruncatingTail
        s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
        label.attributedStringValue = s
    }

    /// 拿起：略微放大
    func lift() { Spring.scale(self, from: 1, to: 1.1, about: iconCenter) }
    func drop() { Spring.scale(self, from: 1.1, to: 1, about: iconCenter, opacity: (Float(alphaValue), 1)) }
    func shrinkAway(from: CGFloat = 1.1) { Spring.scale(self, from: from, to: 0.25, about: iconCenter, opacity: (Float(alphaValue), 0)) }
    private var iconCenter: NSPoint { NSPoint(x: frame.midX, y: frame.minY + iconFrame.midY) }

    var selected = false { didSet { highlight.isHidden = !(selected || mergeTarget) } }
    /// 拖拽时“松手会合并”的提示
    var mergeTarget = false {
        didSet {
            highlight.isHidden = !(selected || mergeTarget)
            highlight.setAffineTransform(mergeTarget ? CGAffineTransform(scaleX: 1.12, y: 1.12) : .identity)
        }
    }
    var pressed = false { didSet { icons.forEach { $0.opacity = pressed ? 0.6 : 1 }; plate.opacity = pressed ? 0.6 : 1 } }
}
