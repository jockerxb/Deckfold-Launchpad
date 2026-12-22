import Foundation

public struct SearchKeys: Equatable {
    var names: [String]      // 小写的名称、别名
    var pinyin: String       // 全拼
    var initials: [String]   // 拼音首字母 / 英文词首字母

    /// ICU 逐字转换不识别多音字，常见于 App 名的词单独列出。
    private static let phrases = ["音乐": "yin yue", "银行": "yin hang", "重庆": "chong qing", "行程": "xing cheng"]

    init(name: String, aliases: [String]) {
        var n: [String] = []
        for s in [name] + aliases {
            let f = Self.fold(s)
            if !f.isEmpty, !n.contains(f) { n.append(f) }
        }
        names = n
        let words = Self.words(name)
        pinyin = words.joined()
        initials = [words.compactMap { $0.first.map(String.init) }.joined()]
        // 混合名称：西文整段保留，汉字取首字母（QQ音乐 → qqyy）
        let mixed = Self.words(name, abbreviateHan: true).joined()
        if !initials.contains(mixed) { initials.append(mixed) }
        for a in aliases {
            let i = Self.words(a).compactMap { $0.first.map(String.init) }.joined()
            if i.count > 1, !initials.contains(i) { initials.append(i) }
        }
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func words(_ s: String, abbreviateHan: Bool = false) -> [String] {
        var src = s
        for (k, v) in phrases {
            let r = abbreviateHan ? v.split(separator: " ").map { String($0.prefix(1)) }.joined(separator: " ") : v
            src = src.replacingOccurrences(of: k, with: " \(r) ")
        }
        var spaced = ""
        for ch in src {
            let isHan = ch.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }
            if isHan {
                let latin = String(ch).applyingTransform(.toLatin, reverse: false) ?? String(ch)
                spaced += " " + (abbreviateHan ? String(latin.prefix(1)) : latin) + " "
            } else { spaced.append(ch) }
        }
        return fold(spaced).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// 越小越靠前；nil 表示不匹配。
    public func score(_ rawQuery: String) -> Int? {
        let q = Self.fold(rawQuery)
        guard !q.isEmpty else { return nil }
        let compact = q.filter { $0.isLetter || $0.isNumber }
        if names.contains(q) { return 0 }
        if names.contains(where: { $0.hasPrefix(q) }) { return 1 }
        if names.contains(where: { $0.contains(" " + q) }) { return 2 }
        if !compact.isEmpty {
            if initials.contains(where: { $0.hasPrefix(compact) }) { return 3 }
            if pinyin.hasPrefix(compact) { return 4 }
        }
        if names.contains(where: { $0.contains(q) }) { return 5 }
        if compact.count > 1, pinyin.contains(compact) { return 6 }
        return nil
    }
}

public enum Search {
    public static func run<T>(_ query: String, in apps: [(T, InstalledApp)]) -> [T] {
        apps.enumerated().compactMap { i, e in e.1.keys.score(query).map { (score: $0, idx: i, item: e.0) } }
            .sorted { ($0.score, $0.idx) < ($1.score, $1.idx) }
            .map(\.item)
    }
}
