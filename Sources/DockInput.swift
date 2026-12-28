import AppKit

// 这里只跟踪程序坞单击. 左键事件始终由系统继续派发.
final class DockInput {
    private let windows = DockWindows()
    private lazy var clicks = ClickMonitor<DockTarget>(
        capture: windows.capture, accepts: DockWindows.accepts,
        apply: windows.apply)
    private var screens: [CGRect] = []

    init() { updateScreens() }
    func cancel() { clicks.cancel() }

    func updateScreens() {
        screens = NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return CGDisplayBounds(number.uint32Value)
        }
        clicks.cancel()
    }

    func receive(_ type: CGEventType, _ event: CGEvent) {
        guard type == .leftMouseDown || clicks.tracking else { return }
        let time = Double(event.timestamp) / 1e9
        switch type {
        case .leftMouseDown:
            guard DockClick.nearDock(event.location, screens: screens),
                  let app = NSWorkspace.shared.frontmostApplication,
                  var click = DockClick(pid: app.processIdentifier, point: event.location,
                                        flags: event.flags, time: time, screens: screens) else { clicks.cancel(); return }
            if click.isLocal {
                // 按下时已收起的窗口由系统恢复, 不能在松开后把它再次收起.
                guard Thread.isMainThread else { clicks.cancel(); return }
                click.localWindow = MainActor.assumeIsolated { LocalDockWindow.current()?.windowNumber }
                guard click.localWindow != nil else { clicks.cancel(); return }
            }
            clicks.begin(click)
        case .leftMouseDragged:
            clicks.move(event.location, flags: event.flags, at: time)
        case .leftMouseUp:
            clicks.end(event.location, flags: event.flags, at: time,
                       front: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        default: break
        }
    }
}
