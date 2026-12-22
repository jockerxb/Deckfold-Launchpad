import AppKit
import DeckfoldCore

/// 把 App 移到废纸篓。只是移动，用户自己清空废纸篓才会真的删除。
public enum Trash {
    public enum Outcome: Equatable {
        case moved
        case cancelled        // 在密码框里点了取消
        case notAllowed       // 不允许 Deckfold 控制访达
        case failed(String)
    }

    /// 系统自带的（系统保护着，本来也删不掉）和 Deckfold 自己不提供这个选项。
    public static func canTrash(_ app: InstalledApp) -> Bool {
        let p = URL(fileURLWithPath: app.path).resolvingSymlinksInPath().path
        return !p.hasPrefix("/System/") && app.bundleID != Bundle.main.bundleIdentifier && p != Bundle.main.bundlePath
    }

    private static func instances(_ app: InstalledApp) -> [NSRunningApplication] {
        let p = URL(fileURLWithPath: app.path).resolvingSymlinksInPath().path
        return NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.resolvingSymlinksInPath().path == p }
    }
    public static func isRunning(_ app: InstalledApp) -> Bool { !instances(app).isEmpty }

    /// 正常退出（和 ⌘Q 一样，不强制：没保存的内容由它自己问）。等到真的退出才算成功，超时就放弃。
    public static func quit(_ app: InstalledApp, timeout: TimeInterval = 10, done: @escaping (Bool) -> Void) {
        instances(app).forEach { $0.terminate() }
        let end = Date().addingTimeInterval(timeout)
        func wait() {
            if !isRunning(app) { done(true) } else if Date() > end { done(false) }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: wait) }
        }
        wait()
    }

    /// 先直接移，不需要任何授权；没权限（属于管理员的 App）再交给访达，由访达弹密码框，和在访达里删除一样，也能放回原处。
    public static func move(_ app: InstalledApp, done: @escaping (Outcome) -> Void) {
        let url = URL(fileURLWithPath: app.path)
        NSWorkspace.shared.recycle([url]) { moved, _ in
            DispatchQueue.main.async {
                if moved[url] != nil || !FileManager.default.fileExists(atPath: url.path) { done(.moved) }
                else { viaFinder(url, done) }
            }
        }
    }

    /// 用 osascript 在后台跑，等密码时不卡住 Deckfold。路径作参数传入，不拼进脚本。
    private static func viaFinder(_ url: URL, _ done: @escaping (Outcome) -> Void) {
        let p = Process(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "on run argv", "-e", "with timeout of 600 seconds",
                       "-e", "tell application \"Finder\" to delete (POSIX file (item 1 of argv) as alias)",
                       "-e", "end timeout", "-e", "end run", url.path]
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        p.terminationHandler = { p in
            let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let gone = !FileManager.default.fileExists(atPath: url.path)
            DispatchQueue.main.async { done(outcome(status: p.terminationStatus, stderr: text, gone: gone)) }
        }
        do { try p.run() } catch { done(.failed(error.localizedDescription)) }
    }

    /// osascript 的错误信息末尾是 “(-1743)” 这样的错误号。
    public static func outcome(status: Int32, stderr: String, gone: Bool) -> Outcome {
        if status == 0 || gone { return .moved }
        let code = stderr.range(of: #"\((-?\d+)\)\s*$"#, options: .regularExpression)
            .map { Int(stderr[$0].dropFirst().dropLast().trimmingCharacters(in: CharacterSet(charactersIn: ") \n"))) ?? 0 } ?? 0
        switch code {
        case -128: return .cancelled
        case -1743, -1744: return .notAllowed
        default:
            let msg = stderr.replacingOccurrences(of: #"^.*execution error: "#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return .failed(msg.isEmpty ? "osascript \(status)" : msg)
        }
    }
}
