import AppKit
import ApplicationServices

private extension AXUIElement {
    func belongs(to app: NSRunningApplication) -> Bool {
        var pid: pid_t = 0
        return AXUIElementGetPid(self, &pid) == .success && pid != getpid() && pid == app.processIdentifier
    }

    func value(_ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, key as CFString, &result) == .success ? result : nil
    }

    func element(_ key: String) -> AXUIElement? {
        guard let value = value(key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let child = value as! AXUIElement
        AXUIElementSetMessagingTimeout(child, 0.06)
        return child
    }

    // 合并跨进程查询, 无需读取标题, 文档路径或内容.
    func minimizedState() -> Bool? {
        let attributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute,
                          "AXFullScreen", kAXModalAttribute] as CFArray
        var result: CFArray?
        if AXUIElementCopyMultipleAttributeValues(self, attributes, [], &result) == .success,
           let values = result as? [Any], values.count == 5,
           let role = values[0] as? String, let subrole = values[1] as? String,
           let minimized = values[2] as? Bool {
            guard role == kAXWindowRole, subrole == kAXStandardWindowSubrole,
                  values[3] as? Bool != true, values[4] as? Bool != true else { return nil }
            return minimized
        }
        // 部分应用不支持一次读取多个属性, 仍需逐项确认.
        guard value(kAXRoleAttribute) as? String == kAXWindowRole,
              value(kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              value("AXFullScreen") as? Bool != true,
              value(kAXModalAttribute) as? Bool != true else { return nil }
        return value(kAXMinimizedAttribute) as? Bool
    }
}

typealias WindowSnapshot = WindowList<AXUIElement>

// 辅助功能操作及窗口顺序由 ClickMonitor 的串行队列管理.
final class WindowSession {
    let owner: NSRunningApplication
    private let application: AXUIElement
    var cycle = WindowCycle<AXUIElement>()

    init?(_ app: NSRunningApplication) {
        guard app.processIdentifier != getpid() else { return nil }
        owner = app
        application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.06)
    }

    var active: Bool {
        !owner.isTerminated && !owner.isHidden &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier == owner.processIdentifier
    }

    func windows() -> WindowSnapshot? {
        let focus = application.element(kAXFocusedWindowAttribute)
        var items = application.value(kAXWindowsAttribute) as? [AXUIElement] ?? []
        if let focus, !items.contains(focus) { items.insert(focus, at: 0) }
        var shown = [AXUIElement]()
        var minimized = [AXUIElement]()
        var seen = Set<AXUIElement>()
        for window in items where seen.insert(window).inserted {
            AXUIElementSetMessagingTimeout(window, 0.06)
            guard let hidden = window.minimizedState() else {
                if window == focus { return nil } // 避免误操作全屏窗口或对话框.
                continue
            }
            if hidden { minimized.append(window) }
            else { shown.append(window) }
        }
        // 部分应用会从 AXWindows 中省略已收起的窗口, 需重新核实这些窗口是否仍存在.
        for prior in cycle.stack where !seen.contains(prior) && prior.minimizedState() == true {
            minimized.append(prior)
        }
        guard !shown.isEmpty || !minimized.isEmpty else { return nil }
        return WindowSnapshot(shown: shown, minimized: minimized, focused: focus)
    }

    func change(_ window: AXUIElement, to direction: Direction, valid: () -> Bool) -> Bool {
        let fold = direction == .fold
        guard valid(), active, window.belongs(to: owner), window.minimizedState() == !fold else { return false }
        let button = fold ? window.element(kAXMinimizeButtonAttribute) : nil
        guard button?.value(kAXEnabledAttribute) as? Bool != false else { return false }
        var settable = DarwinBoolean(false)
        let key = kAXMinimizedAttribute as CFString
        let check = AXUIElementIsAttributeSettable(window, key, &settable)
        guard valid(), active else { return false }
        if check == .success && settable.boolValue {
            let result = AXUIElementSetAttributeValue(window, key, fold ? kCFBooleanTrue : kCFBooleanFalse)
            return result == .success
        }
        if fold, let button, button.belongs(to: owner), button.value(kAXEnabledAttribute) as? Bool == true, valid(), active {
            return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
        }
        return false
    }
}

// 本应用只有一个主设置窗口. 不用辅助功能访问自身, 只把窗口编号传过后台队列.
@MainActor
enum LocalDockWindow {
    static func current() -> NSWindow? {
        guard let app = NSApp, app.isActive, let window = app.keyWindow,
              window === app.mainWindow, window.isVisible, !window.isMiniaturized,
              window.attachedSheet == nil, window.sheetParent == nil, app.modalWindow == nil,
              window.styleMask.contains(.miniaturizable), !window.styleMask.contains(.fullScreen),
              window.standardWindowButton(.miniaturizeButton)?.isEnabled == true else { return nil }
        return window
    }
}

struct DockTarget {
    enum Destination {
        case local(Int)
        case external(WindowSession, WindowSnapshot, Direction)
    }
    let bundle: URL
    let start: CGPoint
    let destination: Destination
}

final class DockWindows {
    private var sessions: [pid_t: WindowSession] = [:]
    private let localWindow: @MainActor () -> NSWindow?

    init(localWindow: @escaping @MainActor () -> NSWindow? = LocalDockWindow.current) {
        self.localWindow = localWindow
    }

    private static func icon(at point: CGPoint) -> URL? {
        // 限定命中测试的进程, 避免屏幕边缘的设置窗口在后台响应辅助功能查询.
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
            .first(where: { !$0.isTerminated }) else { return nil }
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.06)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success,
              let item = hit else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(item, &pid) == .success,
              pid == dock.processIdentifier else { return nil }
        AXUIElementSetMessagingTimeout(item, 0.06)
        guard item.value(kAXSubroleAttribute) as? String == kAXApplicationDockItemSubrole,
              let url = item.value(kAXURLAttribute) as? URL, url.isFileURL else { return nil }
        return url
    }

    func capture(_ click: DockClick) -> DockTarget? {
        guard let url = Self.icon(at: click.start) else { return nil }
        return target(for: click, icon: url)
    }

    func target(for click: DockClick, icon url: URL) -> DockTarget? {
        // 启动和切换应用由 Dock 处理, 仅接管点击前已在前台的应用.
        if click.isLocal {
            guard let number = click.localWindow, DockClick.sameIcon(url, Bundle.main.bundleURL) else { return nil }
            return DockTarget(bundle: url, start: click.start, destination: .local(number))
        }
        guard let owner = NSRunningApplication(processIdentifier: click.pid),
              owner.activationPolicy == .regular, let bundle = owner.bundleURL,
              DockClick.sameIcon(url, bundle) else { return nil }
        sessions = sessions.filter { !$0.value.owner.isTerminated }
        guard let session = sessions[click.pid] ?? WindowSession(owner) else { return nil }
        sessions[click.pid] = session
        guard session.active, let before = session.windows() else { return nil }
        if before.shown.isEmpty || before.minimized.isEmpty {
            session.cycle.record(.restore, current: before)
        }
        // 所有窗口都已收起时, 第一个窗口由系统恢复, 动画未结束也不追加操作.
        guard !before.shown.isEmpty else { return nil }
        return DockTarget(bundle: url, start: click.start,
                          destination: .external(session, before, session.cycle.direction(for: before)))
    }

    static func accepts(_ target: DockTarget, at point: CGPoint) -> Bool {
        if point == target.start { return true }
        guard let url = icon(at: point) else { return false }
        return DockClick.sameIcon(url, target.bundle)
    }

    func apply(_ target: DockTarget, valid: () -> Bool) {
        if case let .local(number) = target.destination {
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                guard valid(), let window = localWindow(), window.windowNumber == number, valid() else { return }
                window.miniaturize(nil)
            }
            return
        }
        guard case let .external(session, before, direction) = target.destination,
              valid(), session.active, let current = session.windows(), valid(), session.active else { return }
        guard let window = session.cycle.target(direction: direction, before: before, current: current) else {
            if current.restoredSince(before) {
                session.cycle.record(.restore, current: current)
            }
            return
        }
        guard session.change(window, to: direction, valid: valid) else { return }
        session.cycle.record(direction, current: current, changed: window)
        if direction == .restore, valid(), session.active, window.belongs(to: session.owner) {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
    }
}
