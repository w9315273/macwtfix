import AppKit
import ApplicationServices

extension WheelSample {
    init(_ e: CGEvent) {
        let integer = e.getIntegerValueField
        let decimal = e.getDoubleValueField
        // AppKit 会把带 Shift 的纵向滚轮改写成横向. 只转换副本, 保护原样放行的事件.
        let inverted = e.copy().flatMap { NSEvent(cgEvent: $0) }?.isDirectionInvertedFromDevice ?? false
        self.init(
            lines: integer(.scrollWheelEventDeltaAxis1),
            fixed: decimal(.scrollWheelEventFixedPtDeltaAxis1),
            points: integer(.scrollWheelEventPointDeltaAxis1),
            horizontal: integer(.scrollWheelEventDeltaAxis2) != 0 ||
                integer(.scrollWheelEventPointDeltaAxis2) != 0 ||
                decimal(.scrollWheelEventFixedPtDeltaAxis2) != 0 ||
                integer(.scrollWheelEventDeltaAxis3) != 0,
            continuous: integer(.scrollWheelEventIsContinuous) != 0,
            phased: integer(.scrollWheelEventScrollPhase) != 0 ||
                integer(.scrollWheelEventMomentumPhase) != 0,
            modifiers: Modifiers(flags: e.flags),
            invertedBySystem: inverted
        )
    }
    func applyLines(to event: CGEvent, reverse: Bool, horizontal: Bool) {
        let sign: Int64 = reverse ? -1 : 1
        if horizontal {
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 0)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
        }
        event.setIntegerValueField(horizontal ? .scrollWheelEventDeltaAxis2 : .scrollWheelEventDeltaAxis1, value: sign &* lines)
        event.setDoubleValueField(horizontal ? .scrollWheelEventFixedPtDeltaAxis2 : .scrollWheelEventFixedPtDeltaAxis1, value: Double(sign) * fixed)
        event.setIntegerValueField(horizontal ? .scrollWheelEventPointDeltaAxis2 : .scrollWheelEventPointDeltaAxis1, value: sign &* points)
    }
}

enum EventOutput {
    static let tag: Int64 = 0x4D4D_6F75_7365

    static func makeSource() -> CGEventSource? {
        guard let source = CGEventSource(stateID: .privateState) ?? CGEventSource(stateID: .combinedSessionState) else { return nil }
        // 避免连续平滑帧反复延长硬件输入抑制期.
        source.localEventsSuppressionInterval = 0
        let allow: CGEventFilterMask = [.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents]
        source.setLocalEventsFilterDuringSuppressionState(allow, state: .eventSuppressionStateSuppressionInterval)
        source.setLocalEventsFilterDuringSuppressionState(allow, state: .eventSuppressionStateRemoteMouseDrag)
        return source
    }

    static func pixels(source: CGEventSource?, amount: Int, horizontal: Bool, flags: CGEventFlags) -> CGEvent? {
        guard amount != 0 else { return nil }
        let value = Int32(clamping: amount)
        // 每帧沿用当前指针位置, 不回放拨轮瞬间的坐标.
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
            wheel1: horizontal ? 0 : value, wheel2: horizontal ? value : 0, wheel3: 0) else { return nil }
        event.flags = flags
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        // 减速已在本地计算, 附加触控板阶段会让窗口在边缘回弹.
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        event.setIntegerValueField(.eventSourceUserData, value: tag)
        return event
    }

    // 立即滚动直接修改原事件的位移字段, 保留硬件坐标和时间戳.
    static func applyDelta(to input: CGEvent, units: CGScrollEventUnit, amount: Int,
                           horizontal: Bool, flags: CGEventFlags) {
        let value = Int32(clamping: amount)
        guard amount != 0, let delta = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2,
            wheel1: horizontal ? 0 : value, wheel2: horizontal ? value : 0, wheel3: 0) else { return }
        input.flags = flags
        for field: CGEventField in [.scrollWheelEventIsContinuous,
            .scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2,
            .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2] {
            input.setIntegerValueField(field, value: delta.getIntegerValueField(field))
        }
        for field: CGEventField in [.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2] {
            input.setDoubleValueField(field, value: delta.getDoubleValueField(field))
        }
    }
}

final class EventEngine {
    // 鼠标监听和计时器都在主循环上, 不全局监听键盘事件.
    private var port: CFMachPort?
    private var dock: DockInput?
    private(set) var modules: Modules
    func updateScreens() { dock?.updateScreens() }
    private var source: CFRunLoopSource?
    private lazy var synthetic = EventOutput.makeSource()
    private var pressed: [Int: Press] = [:]
    private var timers: [Int: Timer] = [:]
    private var cancelled: Set<Int> = []
    private var escape: GestureEscape?
    let capture = ButtonCapture()
    var isCapturePoint: (CGPoint) -> Bool = { _ in false }
    private var cadence = WheelCadence()
    private let animation = ScrollAnimator()
    private var outputFlags: CGEventFlags = []
    var preferences = Preferences() { didSet { cadence.reset(); cancelMotion() } }
    var usesDisplayLink: Bool { animation.usesDisplayLink }
    private let onAction: ((Action) -> Void)?
    private let detectOverview: () -> MissionControlState
    private var actionGeneration: UInt = 0
    private let terminalAt: (CGPoint) -> Bool
    private let postFrame: (CGEvent) -> Void
    var onDisabled: () -> Void = {}
    var active: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    init(modules: Modules = .all,
         onAction: ((Action) -> Void)? = nil,
         detectOverview: @escaping () -> MissionControlState = MissionControlState.detect,
         terminalAt: @escaping (CGPoint) -> Bool = TerminalTarget().contains,
         postFrame: @escaping (CGEvent) -> Void = { $0.post(tap: .cgSessionEventTap) }) {
        self.modules = modules
        self.onAction = onAction
        self.detectOverview = detectOverview
        self.terminalAt = terminalAt
        self.postFrame = postFrame
        animation.onFrame = { [weak self] delta, horizontal in
            guard let self, let synthetic = self.synthetic,
                  let frame = EventOutput.pixels(source: synthetic, amount: delta, horizontal: horizontal,
                                                flags: self.outputFlags) else { return }
            // 光标滑进终端时及时丢弃上一窗口的惯性, 即使用户此刻已松开滚轮.
            if self.terminalAt(frame.location) {
                self.cadence.reset()
                self.cancelMotion()
                return
            }
            self.postFrame(frame)
        }
    }

    func start(_ requested: Modules) -> Bool {
        if active, modules == requested { return true }
        guard !requested.isEmpty else { stop(); return false }
        if active {
            // 重建监听时只清理刚关闭的模块, 保留其他模块的手势和窗口顺序.
            disconnect()
            if !requested.contains(.dock) {
                dock?.cancel()
                dock = nil
            }
            if !requested.contains(.buttons) {
                actionGeneration &+= 1
                resetButtons()
                cancelled.removeAll()
                escape = nil
            }
            if !requested.contains(.scroll) {
                cancelMotion()
                cadence.reset()
            }
        } else {
            stop()
        }
        modules = requested
        let types = requested.eventTypes
        let mask = types.reduce(CGEventMask(0)) { $0 | CGEventMask(1) << $1.rawValue }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, pointer in
                guard let pointer else { return Unmanaged.passUnretained(event) }
                let engine = Unmanaged<EventEngine>.fromOpaque(pointer).takeUnretainedValue()
                return engine.receive(type, event) ? Unmanaged.passUnretained(event) : nil
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { stop(); return false }
        guard let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            stop()
            return false
        }
        port = tap
        source = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard active else { stop(); return false }
        if requested.contains(.buttons), escape == nil {
            escape = GestureEscape { [weak self] in self?.cancelGesture() }
        }
        if requested.contains(.dock), dock == nil { dock = DockInput() }
        return true
    }

    private func disconnect() {
        if let tap = port {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
        port = nil
    }

    func stop() {
        disconnect()
        clearPending()
        escape = nil
        dock = nil
        modules = []
    }

    private var canCancelGesture: Bool {
        !capture.isEmpty || pressed.values.contains(where: { !$0.didHold })
    }

    private func updateEscape() {
        if canCancelGesture {
            escape?.arm()
        } else {
            escape?.disarm()
        }
    }

    // 取消后继续接住松键, 避免浏览器收到孤立的松键并跳转.
    @discardableResult func cancelGesture() -> Bool {
        guard canCancelGesture else { return false }
        cancelled.formUnion(pressed.keys)
        cancelled.formUnion(capture.numbers)
        resetButtons()
        return true
    }

    func cancelCapture() {
        guard !capture.isEmpty else { return }
        cancelled.formUnion(capture.numbers)
        capture.cancel()
        updateEscape()
    }

    private func resetButtons() {
        escape?.disarm()
        for timer in timers.values { timer.invalidate() }
        timers.removeAll()
        pressed.removeAll()
        capture.cancel()
    }

    func clearPending() {
        dock?.cancel()
        actionGeneration &+= 1
        resetButtons()
        cancelled.removeAll()
        cancelMotion()
        cadence.reset()
    }

    func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            clearPending()
            if type == .tapDisabledByTimeout, let port {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            if type == .tapDisabledByUserInput || !active {
                DispatchQueue.main.async { [weak self] in self?.onDisabled() }
            }
            return true
        }
        if event.getIntegerValueField(.eventSourceUserData) == EventOutput.tag { return true }
        if type == .leftMouseDown || type == .leftMouseUp || type == .leftMouseDragged {
            if modules.contains(.dock) { dock?.receive(type, event) }
            return true
        }
        if type == .scrollWheel {
            guard modules.contains(.scroll) else { return true }
            if modules.contains(.buttons), isCapturePoint(event.location) {
                cadence.reset()
                cancelMotion()
                return false
            }
            return scroll(event)
        }
        guard modules.contains(.buttons),
              type == .otherMouseDown || type == .otherMouseDragged || type == .otherMouseUp else { return true }
        let number = Int(event.getIntegerValueField(.mouseEventButtonNumber)) + 1
        return !consumeButton(type, number: number, at: Double(event.timestamp) / 1e9,
                              location: event.location, recording: type == .otherMouseDown && isCapturePoint(event.location))
    }

    // 全局监听和窗口录入都用 Quartz 坐标, 仅起点决定是否录入.
    func consumeButton(_ type: CGEventType, number: Int, at time: TimeInterval,
                       location: CGPoint, recording: Bool) -> Bool {
        guard number >= 3 else { return false }
        if type == .otherMouseDown {
            actionGeneration &+= 1
            cadence.reset()
            cancelMotion()
            timers.removeValue(forKey: number)?.invalidate()
            pressed[number] = nil
            cancelled.remove(number)
            capture.cancel(number)
            defer { updateEscape() }
            if recording {
                capture.begin(number, at: time, threshold: preferences.holdTime, location: location)
                return true
            }
            guard let press = Press(number: number, at: time, prefs: preferences, location: location) else { return false }
            pressed[number] = press
            if press.needsHoldTimer {
                let timer = Timer(fire: Date(timeIntervalSinceNow: press.limit), interval: 0, repeats: false) { [weak self] timer in
                    guard let self, self.timers[number] === timer else { return }
                    self.escape?.checkState()
                    self.timers[number] = nil
                    if let action = self.pressed[number]?.held() {
                        self.updateEscape()
                        self.execute(action)
                    }
                }
                timers[number] = timer
                RunLoop.main.add(timer, forMode: .common)
            }
            return true
        }
        if type == .otherMouseUp { escape?.checkState() }
        if cancelled.contains(number) {
            if type == .otherMouseUp { cancelled.remove(number) }
            return true
        }
        if capture.owns(number) {
            if type == .otherMouseUp {
                capture.end(number, at: time, location: location)
                updateEscape()
            } else if type == .otherMouseDragged {
                capture.move(number, at: time, location: location)
            }
            return true
        }
        if type == .otherMouseUp, let press = pressed.removeValue(forKey: number) {
            timers.removeValue(forKey: number)?.invalidate()
            updateEscape()
            if let action = press.released(at: time, location: location) { execute(action) }
            return true
        }
        return pressed[number] != nil
    }

    private func execute(_ action: Action) {
        actionGeneration &+= 1
        if action == .exitOrMinimize {
            // 跨进程查询放在后台, 过期结果不能误操作新窗口.
            let generation = actionGeneration
            let start = ProcessInfo.processInfo.systemUptime
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            DispatchQueue.global(qos: .userInteractive).async { [weak self, detectOverview] in
                guard let resolved = detectOverview().action else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.actionGeneration == generation,
                          ProcessInfo.processInfo.systemUptime - start < 0.25,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == front else { return }
                    self.execute(resolved)
                }
            }
            return
        }
        if let onAction { onAction(action); return }
        if action == .missionControl {
            DispatchQueue.main.async {
                let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
        } else if let value = action.shortcut {
            send(value)
        }
    }

    private func send(_ value: Shortcut) {
        guard let synthetic,
              let down = CGEvent(keyboardEventSource: synthetic, virtualKey: value.code, keyDown: true),
              let up = CGEvent(keyboardEventSource: synthetic, virtualKey: value.code, keyDown: false) else { return }
        for key in [down, up] {
            key.flags = CGEventFlags(rawValue: value.modifiers.rawValue)
            key.setIntegerValueField(.eventSourceUserData, value: EventOutput.tag)
            key.post(tap: .cgSessionEventTap)
        }
    }

    private func scroll(_ event: CGEvent) -> Bool {
        let sample = WheelSample(event)
        let time = Double(event.timestamp) / 1e9
        let result: ScrollResult
        if sample.isWheel && terminalAt(event.location) {
            cadence.reset()
            result = ScrollPolicy.resolve(sample, preferences, slow: false, byLine: true)
        } else {
            result = cadence.resolve(sample, preferences, at: time)
        }
        switch result {
        case .pass:
            if !sample.phased && !sample.continuous && !sample.horizontal && sample.signedPoints == 0 {
                return true
            }
            cancelMotion()
            return true
        case .zoom(let inward):
            cancelMotion()
            send(inward ? Shortcut(24, .command, "=") : Shortcut(27, .command, "-"))
            return false
        case .lines(let reverse, let horizontal):
            cancelMotion()
            if horizontal { event.flags.subtract(.init(rawValue: sample.modifiers.rawValue)) }
            if horizontal || reverse { sample.applyLines(to: event, reverse: reverse, horizontal: horizontal) }
            return true
        case .lineStep(let amount, let horizontal):
            let flags = event.flags.subtracting(.init(rawValue: sample.modifiers.rawValue))
            cancelMotion()
            EventOutput.applyDelta(to: event, units: .line, amount: amount, horizontal: horizontal, flags: flags)
            return true
        case .pixels(let amount, let horizontal):
            let flags = event.flags.subtracting(.init(rawValue: sample.modifiers.rawValue))
            cancelMotion()
            EventOutput.applyDelta(to: event, units: .pixel, amount: amount, horizontal: horizontal, flags: flags)
            return true
        case .smooth(let step):
            let flags = event.flags.subtracting(.init(rawValue: sample.modifiers.rawValue))
            if synthetic == nil {
                cancelMotion()
                EventOutput.applyDelta(to: event, units: .pixel, amount: step.amount, horizontal: step.horizontal, flags: flags)
                return true
            }
            if flags != outputFlags { cancelMotion() }
            outputFlags = flags
            animation.enqueue(step)
            return false
        }
    }

    private func cancelMotion() { animation.cancel() }
}
