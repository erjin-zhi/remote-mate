import AppKit
import IOKit
import IOKit.pwr_mgt

/// 物理屏幕盖状态，与「合盖不休眠」设置相互独立。
enum LidState: Equatable {
    case open, closed, unknown, unavailable

    static func read(from properties: [String: Any]?, hasDetectedLid: Bool = false) -> LidState {
        // 读取失败不能当作没有盖子，否则可能绕过「仅合盖」限制。
        guard let properties else { return .unknown }
        // 已确认有屏幕盖的机器不会因为属性暂时缺失变成无盖设备。
        guard let value = properties[kAppleClamshellStateKey] else {
            return hasDetectedLid ? .unknown : .unavailable
        }
        guard CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID(),
              let closed = value as? Bool else { return .unknown }
        return closed ? .closed : .open
    }
}

@MainActor
final class LidMonitor: ObservableObject {
    @Published private(set) var state: LidState = .unknown

    private var rootDomain: io_service_t = 0
    private var notification: io_object_t = 0
    private var notificationPort: IONotificationPortRef?
    private var runLoopSource: CFRunLoopSource?
    private var wakeObserver: NSObjectProtocol?
    private var refreshTimer: Timer?
    private var hasDetectedLid = false

    init() {
        refresh()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
    }

    deinit {
        refreshTimer?.invalidate()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        if notification != 0 { IOObjectRelease(notification) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        if let notificationPort { IONotificationPortDestroy(notificationPort) }
        if rootDomain != 0 { IOObjectRelease(rootDomain) }
    }

    /// 系统通知始终可用，只有远程模式需要合盖自动切换时才启用轮询兜底。
    func setPollingEnabled(_ enabled: Bool) {
        guard enabled else {
            refreshTimer?.invalidate()
            refreshTimer = nil
            return
        }
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
        refresh()
    }

    func refresh() {
        if rootDomain == 0 {
            rootDomain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        }
        guard rootDomain != 0 else {
            update(.unknown)
            return
        }
        if notification == 0 { observeChanges() }

        // 单属性 API 的 nil 无法区分读取失败与属性缺失，因此保留有结果码的字典读取。
        var properties: Unmanaged<CFMutableDictionary>?
        let result = IORegistryEntryCreateCFProperties(rootDomain, &properties, kCFAllocatorDefault, 0)
        let values = properties?.takeRetainedValue() as? [String: Any]
        update(result == KERN_SUCCESS ? LidState.read(from: values, hasDetectedLid: hasDetectedLid) : .unknown)
    }

    private func update(_ newState: LidState) {
        if newState == .open || newState == .closed { hasDetectedLid = true }
        if state != newState { state = newState }
    }

    private func observeChanges() {
        if notificationPort == nil {
            guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
            guard let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() else {
                IONotificationPortDestroy(port)
                return
            }
            notificationPort = port
            runLoopSource = source
            // 菜单栏面板打开、控件追踪期间也能接收合盖事件。
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        guard let notificationPort else { return }
        // 合盖消息属于 root domain 的 general interest；统一重新读取属性，
        // 不依赖 Swift 无法直接导入的 kIOPMMessageClamshellStateChange 宏。
        let callback: IOServiceInterestCallback = { context, _, _, _ in
            guard let context else { return }
            let monitor = Unmanaged<LidMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }
        let result = IOServiceAddInterestNotification(
            notificationPort, rootDomain, kIOGeneralInterest, callback,
            Unmanaged.passUnretained(self).toOpaque(), &notification
        )
        if result != KERN_SUCCESS { notification = 0 }
    }
}
