import AppKit
import CoreGraphics
import QuartzCore

// 录入跟到松键为止. 计时器只更新预览, 保证按住后仍可拖动或取消.
final class ButtonCapture {
    private struct Pending {
        let motion: ButtonMotion
        let deadline: TimeInterval
        var preview: GestureKind = .click
        var timer: Timer?

        func kind(at time: TimeInterval, location: CGPoint) -> GestureKind {
            motion.direction(at: location) ?? (time >= deadline ? .hold : .click)
        }
    }

    var onPreview: (Int, GestureKind) -> Void = { _, _ in }
    var onGesture: (Int, GestureKind) -> Void = { _, _ in }
    var onCancel: () -> Void = {}
    private var pending: [Int: Pending] = [:]
    var numbers: [Int] { Array(pending.keys) }
    var isEmpty: Bool { pending.isEmpty }
    func owns(_ number: Int) -> Bool { pending[number] != nil }

    func begin(_ number: Int, at time: TimeInterval, threshold: TimeInterval, location: CGPoint) {
        guard number >= 3 else { return }
        pending[number]?.timer?.invalidate()
        let timer = Timer(fire: Date(timeIntervalSinceNow: threshold), interval: 0, repeats: false) { [weak self] timer in
            guard let self, let current = self.pending[number], current.timer === timer else { return }
            self.pending[number]?.timer = nil
            if current.preview == .click { self.preview(number, .hold) }
        }
        pending[number] = Pending(motion: ButtonMotion(origin: location), deadline: time + threshold, timer: timer)
        RunLoop.main.add(timer, forMode: .common)
        onPreview(number, .click)
    }

    private func preview(_ number: Int, _ kind: GestureKind) {
        guard pending[number]?.preview != kind else { return }
        pending[number]?.preview = kind
        onPreview(number, kind)
    }

    func move(_ number: Int, at time: TimeInterval, location: CGPoint) {
        guard let current = pending[number] else { return }
        preview(number, current.kind(at: time, location: location))
    }

    func end(_ number: Int, at time: TimeInterval, location: CGPoint) {
        guard let current = pending.removeValue(forKey: number) else { return }
        current.timer?.invalidate()
        onGesture(number, current.kind(at: time, location: location))
        if let next = pending.first { onPreview(next.key, next.value.preview) }
    }

    func cancel(_ number: Int) {
        guard let current = pending.removeValue(forKey: number) else { return }
        current.timer?.invalidate()
        if let next = pending.first { onPreview(next.key, next.value.preview) }
        else { onCancel() }
    }

    func cancel() {
        guard !pending.isEmpty else { return }
        for press in pending.values { press.timer?.invalidate() }
        pending.removeAll()
        onCancel()
    }
}

// 以指针所在的显示器为准, 避免设置窗口所在屏幕改变滚动节奏.
private final class ScrollClock: NSObject {
    var onTick: (Double) -> Void = { _ in }
    private(set) var link: CADisplayLink?
    private var timer: DispatchSourceTimer?
    private var lastSync = 0.0
    var active: Bool { link != nil || timer != nil }

    func start() {
        guard !active else { return }
        guard NSApp != nil else { useTimer(fps: 120); return }
        let point = NSEvent.mouseLocation
        guard let display = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else {
            useTimer(fps: 60)
            return
        }
        let fps = min(240, max(30, display.maximumFramesPerSecond))
        let link = display.displayLink(target: self, selector: #selector(refresh(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: Float(min(60, fps)),
                                                        maximum: Float(fps), preferred: Float(fps))
        self.link = link
        lastSync = CACurrentMediaTime()
        link.add(to: .main, forMode: .common)
        // 屏幕切换或休眠可能停止刷新回调, 仅在回调中断时使用计时器.
        let watchdog = DispatchSource.makeTimerSource(queue: .main)
        watchdog.schedule(deadline: .now() + .milliseconds(55), repeating: .milliseconds(55))
        watchdog.setEventHandler { [weak self] in
            guard let self, self.link != nil, CACurrentMediaTime() - self.lastSync > 0.050 else { return }
            self.stop()
            self.useTimer(fps: fps)
        }
        timer = watchdog
        watchdog.resume()
    }

    @objc private func refresh(_ tick: CADisplayLink) {
        guard tick === link else { return }
        lastSync = CACurrentMediaTime()
        // 采用稳定的屏幕时间, 降低回调到达抖动对速度的影响.
        let sample = (tick.targetTimestamp + tick.timestamp) / 2
        onTick(abs(sample - lastSync) < 0.035 ? sample : lastSync)
    }

    private func useTimer(fps: Int) {
        let source = DispatchSource.makeTimerSource(queue: .main)
        let interval = DispatchTimeInterval.nanoseconds(1_000_000_000 / fps)
        source.schedule(deadline: .now() + interval, repeating: interval, leeway: .microseconds(300))
        source.setEventHandler { [weak self] in self?.onTick(CACurrentMediaTime()) }
        timer = source
        source.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        link?.invalidate()
        link = nil
    }
}

final class ScrollAnimator {
    var onFrame: (Int, Bool) -> Void = { _, _ in }
    var usesDisplayLink: Bool { clock.link != nil }
    private var stream = ScrollStream()
    private var lastFrame: TimeInterval = 0
    private let clock = ScrollClock()

    init() { clock.onTick = { [weak self] time in self?.tick(at: time) } }

    func enqueue(_ step: WheelStep) {
        guard step.amount != 0, step.driveTime > 0 else { return }
        let now = CACurrentMediaTime()
        if !stream.accepts(step) || now - lastFrame > 0.5 { cancel() }
        stream.append(step, at: now)
        if !clock.active {
            lastFrame = now
            clock.start()
        }
    }

    private func tick(at time: Double) {
        guard clock.active else { return }
        if time - lastFrame > 0.5 { cancel(); return }
        lastFrame = time
        let delta = stream.advance(to: time)
        if delta != 0 {
            onFrame(delta, stream.horizontal)
        }
        if stream.complete { cancel() }
    }

    func cancel() {
        guard clock.active else { return }
        clock.stop()
        stream = ScrollStream()
    }

    deinit { clock.stop() }
}
