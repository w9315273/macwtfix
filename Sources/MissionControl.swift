import AppKit
import ApplicationServices

// 只读系统宿主的直接子元素标识, 无需查看窗口标题或内容.
enum MissionControlState: Equatable {
    case desktop, overview, unknown

    var action: Action? {
        switch self {
        case .overview: return .shortcut(Shortcut(GestureEscape.key, [], "Esc"))
        case .desktop: return .minimize
        case .unknown: return nil
        }
    }

    static func detect() -> Self {
        // 兼容新旧系统的两种层级, 新系统的 Dock 仍可能保留空容器.
        let hosts = ["com.apple.WindowManager", "com.apple.dock"]
        var readDock = false
        for name in hosts {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: name) {
                let state = inspect(pid: app.processIdentifier)
                if state == .overview { return .overview }
                if name == "com.apple.dock" && state == .desktop { readDock = true }
            }
        }
        return readDock ? .desktop : .unknown
    }

    static func isOverviewGroup(_ identifier: String) -> Bool {
        identifier == "mc" || identifier == "mc.display"
    }

    private static func inspect(pid: pid_t) -> Self {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.05)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement], !children.isEmpty else { return .unknown }
        var complete = true
        for child in children {
            AXUIElementSetMessagingTimeout(child, 0.05)
            var id: CFTypeRef?
            switch AXUIElementCopyAttributeValue(child, kAXIdentifierAttribute as CFString, &id) {
            case .success:
                if let name = id as? String, isOverviewGroup(name) { return .overview }
            case .attributeUnsupported, .noValue: break
            default: complete = false
            }
        }
        return complete ? .desktop : .unknown
    }
}
