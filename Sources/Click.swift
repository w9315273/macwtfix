import Foundation
import CoreGraphics

struct DockClick {
    let pid: pid_t
    let start: CGPoint
    let time: TimeInterval
    var isLocal: Bool { pid == getpid() }
    var localWindow: Int?
    static let modifiers: CGEventFlags = [.maskShift, .maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn]
    static let tolerance: CGFloat = 5
    static let holdLimit = 0.45

    // 只在屏幕底部和两侧查询 Dock, 为图标放大和自动隐藏留出空间.
    static func nearDock(_ point: CGPoint, screens: [CGRect]) -> Bool {
        screens.contains { frame in
            frame.contains(point) && min(point.x - frame.minX, frame.maxX - point.x, frame.maxY - point.y) <= 220
        }
    }

    init?(pid: pid_t, point: CGPoint, flags: CGEventFlags, time: TimeInterval, screens: [CGRect]) {
        guard pid > 0, Self.nearDock(point, screens: screens),
              flags.intersection(Self.modifiers).isEmpty else { return nil }
        self.pid = pid
        self.start = point
        self.time = time
    }

    func matches(_ point: CGPoint, flags: CGEventFlags, at now: TimeInterval) -> Bool {
        flags.intersection(Self.modifiers).isEmpty && now >= time && now < time + Self.holdLimit &&
            hypot(point.x - start.x, point.y - start.y) <= Self.tolerance
    }

    static func sameIcon(_ item: URL, _ app: URL) -> Bool {
        guard item.isFileURL, app.isFileURL else { return false }
        return item.standardizedFileURL.path == app.standardizedFileURL.path ||
            item.resolvingSymlinksInPath().path == app.resolvingSymlinksInPath().path
    }
}

final class ClickMonitor<Target> {
    private let queue = DispatchQueue(label: "local.macwtfix.dock", qos: .userInitiated)
    private let capture: (DockClick) -> Target?
    private let accepts: (Target, CGPoint) -> Bool
    private let apply: (Target, () -> Bool) -> Void
    private let lock = NSLock()
    private var sequence: UInt = 0

    // 按下时固定目标. 辅助功能查询只在串行队列中进行, 避免阻塞鼠标事件.
    private final class Press {
        let click: DockClick
        let ticket: UInt
        var target: Target?

        init(_ click: DockClick, ticket: UInt) {
            self.click = click
            self.ticket = ticket
        }
    }

    private var pending: Press?
    var tracking: Bool { pending != nil }

    init(capture: @escaping (DockClick) -> Target?,
         accepts: @escaping (Target, CGPoint) -> Bool = { _, _ in true },
         apply: @escaping (Target, () -> Bool) -> Void) {
        self.capture = capture
        self.accepts = accepts
        self.apply = apply
    }

    func cancel() {
        lock.withLock { sequence &+= 1 }
        pending = nil
    }

    func begin(_ click: DockClick?) {
        cancel()
        guard let click else { return }
        let press = Press(click, ticket: lock.withLock { sequence })
        pending = press
        queue.async { [weak self] in
            guard let self, self.current(press.ticket) else { return }
            press.target = self.capture(click)
        }
    }

    func move(_ point: CGPoint, flags: CGEventFlags, at time: TimeInterval) {
        if let pending, !pending.click.matches(point, flags: flags, at: time) { cancel() }
    }

    func end(_ point: CGPoint, flags: CGEventFlags, at time: TimeInterval, front: pid_t?) {
        guard let press = pending else { return }
        guard press.click.pid == front, press.click.matches(point, flags: flags, at: time) else {
            cancel()
            return
        }
        pending = nil
        let released = DispatchTime.now()
        let expires = released + .milliseconds(300)
        queue.async { [weak self] in
            // 趁 Dock 仍可见时核对松开位置, 再给系统留出处理原生点击的时间.
            guard let self, self.current(press.ticket), let target = press.target,
                  self.accepts(target, point) else { return }
            // 本进程的窗口操作会直接进入 AppKit. 在实际执行队列上再次检查取消和过期.
            let destination = press.click.isLocal ? DispatchQueue.main : self.queue
            destination.asyncAfter(deadline: released + .milliseconds(75)) { [weak self] in
                guard let self, self.current(press.ticket), DispatchTime.now() < expires else { return }
                self.apply(target) {
                    self.current(press.ticket) && DispatchTime.now() < expires
                }
            }
        }
    }

    private func current(_ ticket: UInt) -> Bool { lock.withLock { sequence == ticket } }
}
