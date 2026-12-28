import AppKit
import CoreGraphics

// 滚轮可直接滚动后台窗口. 只有无法确定指针下的窗口时才参考前台应用.
final class TerminalTarget {
    static let identifier = "com.apple.Terminal"
    private var cached: (window: CGWindowID, terminal: Bool, expires: TimeInterval)?

    func contains(_ point: CGPoint) -> Bool {
        guard let primary = NSScreen.screens.first else { return isFrontmost }
        let screenPoint = CGPoint(x: point.x, y: primary.frame.maxY - point.y)
        let number = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
        return matches(window: number, at: ProcessInfo.processInfo.systemUptime,
                       owner: Self.owner, fallback: isFrontmost)
    }

    private var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.identifier
    }

    // 每帧核对窗口号, 同一窗口短时复用判断结果. 不在事件回调中跨进程查询辅助功能.
    func matches(window: Int, at time: TimeInterval, owner: (CGWindowID) -> String?,
                 fallback: @autoclosure () -> Bool) -> Bool {
        guard let id = CGWindowID(exactly: window), id != kCGNullWindowID else { return fallback() }
        if let cached, cached.window == id, time < cached.expires { return cached.terminal }
        guard let bundle = owner(id) else { return fallback() }
        let terminal = bundle == Self.identifier
        cached = (id, terminal, time + 0.5)
        return terminal
    }

    private static func owner(_ id: CGWindowID) -> String? {
        guard let pid = ownerPID(id) else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    static func ownerPID(_ id: CGWindowID) -> pid_t? {
        // 限定为单个窗口的所属进程. 不取窗口标题, 不截屏, 不读取终端内容.
        guard let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [NSDictionary],
              let window = info.first, window[kCGWindowNumber] as? CGWindowID == id else { return nil }
        return window[kCGWindowOwnerPID] as? pid_t
    }
}
