import DeckfoldCore
import AppKit
import IOKit

/// 旁听触控板的原始触摸（私有框架 MultitouchSupport，不需要授权，拦不住系统手势）。
/// 接口不可用时 isAvailable 为 false，其余功能不受影响。
public final class Trackpad {
    public static let shared = Trackpad()

    fileprivate typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private typealias Create = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (UnsafeMutableRawPointer, Callback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias Running = @convention(c) (UnsafeMutableRawPointer) -> Bool
    private struct API { let create: Create, register: Register, unregister: Register, start: Start, stop: Stop, running: Running }

    private let api: API? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW) else { return nil }
        func f<T>(_ n: String, _ t: T.Type) -> T? { dlsym(h, n).map { unsafeBitCast($0, to: t) } }
        guard let c = f("MTDeviceCreateList", Create.self), let r = f("MTRegisterContactFrameCallback", Register.self),
              let u = f("MTUnregisterContactFrameCallback", Register.self), let s = f("MTDeviceStart", Start.self),
              let p = f("MTDeviceStop", Stop.self), let q = f("MTDeviceIsRunning", Running.self) else { return nil }
        return API(create: c, register: r, unregister: u, start: s, stop: p, running: q)
    }()

    public var isAvailable: Bool { api != nil }
    public private(set) var deviceCount = 0
    public var onGesture: ((PinchRecognizer.Gesture) -> Void)?

    private var enabled = false
    private var devices: CFArray?
    private var restartTimer: Timer?
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var observers: [NSObjectProtocol] = []

    // 触摸回调在系统线程
    private let lock = NSLock()
    private var recognizers: [UnsafeMutableRawPointer: PinchRecognizer] = [:]

    private init() {}

    public func setEnabled(_ on: Bool) {
        guard isAvailable, on != enabled else { return }
        enabled = on
        if on { connect(); watch() } else { unwatch(); disconnect() }
    }

    private func connect() {
        guard let api, let list = api.create()?.takeRetainedValue() else { deviceCount = 0; return }
        devices = list
        deviceCount = 0
        for i in 0..<CFArrayGetCount(list) {
            guard let p = CFArrayGetValueAtIndex(list, i) else { continue }
            let d = UnsafeMutableRawPointer(mutating: p)
            api.register(d, callback)
            if api.start(d, 0) == 0 { deviceCount += 1 }
        }
    }

    private func disconnect() {
        guard let api, let list = devices else { return }
        for i in 0..<CFArrayGetCount(list) {
            guard let p = CFArrayGetValueAtIndex(list, i) else { continue }
            let d = UnsafeMutableRawPointer(mutating: p)
            api.unregister(d, callback)
            if api.running(d) { _ = api.stop(d) } // 已断开的设备不能再 stop
        }
        devices = nil
        deviceCount = 0
        lock.lock(); recognizers.removeAll(); lock.unlock()
        // 回调线程可能还在用这些设备，晚一点再释放
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { withExtendedLifetime(list) {} }
    }

    public func reconnect() {
        guard enabled else { return }
        disconnect()
        connect()
        NSLog("Deckfold 触控板重新连接：%d 个", deviceCount)
    }

    /// 唤醒、插拔会连着来好几个通知，合并成一次；设备也需要一点时间就绪。
    private func scheduleReconnect() {
        restartTimer?.invalidate()
        restartTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in self?.reconnect() }
    }

    private func watch() {
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.scheduleReconnect() })
        }
        guard let p = IONotificationPortCreate(kIOMainPortDefault) else { return }
        port = p
        IONotificationPortSetDispatchQueue(p, .main)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var it: io_iterator_t = 0
            let ok = IOServiceAddMatchingNotification(p, type, IOServiceMatching("AppleMultitouchDevice"), { ctx, it in
                Trackpad.drain(it)
                Unmanaged<Trackpad>.fromOpaque(ctx!).takeUnretainedValue().scheduleReconnect()
            }, ctx, &it)
            if ok == KERN_SUCCESS { Self.drain(it); iterators.append(it) } // 取空才会开始通知
        }
    }
    private static func drain(_ it: io_iterator_t) {
        while case let o = IOIteratorNext(it), o != 0 { IOObjectRelease(o) }
    }
    private func unwatch() {
        restartTimer?.invalidate(); restartTimer = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        if let p = port { IONotificationPortDestroy(p); port = nil }
    }

    /// 每根手指 96 字节：状态在 +20（3、4 为接触中），归一化坐标在 +32、+36。
    fileprivate func frame(_ device: UnsafeMutableRawPointer, _ touches: UnsafeMutableRawPointer?, _ count: Int) {
        var pts: [(x: Double, y: Double)] = []
        if count >= 4, count <= 16, let t = touches { // 不到四指不解析，省电
            for i in 0..<count {
                let b = t.advanced(by: i * 96)
                let s = b.load(fromByteOffset: 20, as: Int32.self)
                let x = b.load(fromByteOffset: 32, as: Float.self), y = b.load(fromByteOffset: 36, as: Float.self)
                guard s == 3 || s == 4, x >= -0.2, x <= 1.2, y >= -0.2, y <= 1.2 else { continue }
                pts.append((Double(x) * 1.6, Double(y))) // 触控板长宽比约 1.6
            }
        } else if count > 1 { pts = Array(repeating: (x: 0, y: 0), count: min(count, 3)) }
        lock.lock()
        let g = recognizers[device, default: PinchRecognizer()].feed(pts)
        lock.unlock()
        if let g { DispatchQueue.main.async { if self.enabled { self.onGesture?(g) } } }
    }
}

private let callback: Trackpad.Callback = { device, touches, count, _, _ in
    if let device { Trackpad.shared.frame(device, touches, Int(count)) }
    return 0
}
