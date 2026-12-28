import AppKit
import Carbon.HIToolbox
import SwiftUI
import Foundation

// 测试在内存中构造事件, 不安装全局监听或改写用户配置.
let checkDisplay = CommandLine.arguments.contains("--display-clock")
let checkEscape = CommandLine.arguments.contains("--escape")
let settingsOnly = CommandLine.arguments.contains("--settings-only")
if checkDisplay || checkEscape || settingsOnly {
    _ = NSApplication.shared
    print("Screen clock test, available refresh rates", NSScreen.screens.map(\.maximumFramesPerSecond))
}
var checks = 0
var failures = 0
func expect(_ value: @autoclosure () -> Bool, _ label: String, line: Int = #line) {
    checks += 1
    if !value() {
        print("FAIL \(line): \(label)")
        failures += 1
    }
}

if settingsOnly {
    checkSettingsCapture()
    print("\(checks - failures)/\(checks) settings checks passed")
    exit(failures == 0 ? 0 : 1)
}

var prefs = Preferences()
expect(Action.options.contains(.appExpose) && Action.appExpose.title == "App Exposé", "App Exposé in action menu")
expect(Action.appExpose.shortcut == Shortcut(125, .control, "↓"), "App Exposé uses Control-Down")
var exposeConfig = Preferences()
exposeConfig.addBinding(.init(number: 4, kind: .dragDown, action: .appExpose))
let savedExpose = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(exposeConfig))
expect(Press(number: 4, at: 0, prefs: savedExpose)?.released(at: 1, location: CGPoint(x: 1, y: 70)) == .appExpose, "saved downward drag resolves to App Exposé")
let raw = WheelSample(lines: 1, fixed: 1.5, points: 20, horizontal: false, continuous: false,
                      phased: false, modifiers: [], invertedBySystem: false)
func resolve(_ sample: WheelSample, slow: Bool = false) -> ScrollResult {
    ScrollPolicy.resolve(sample, prefs, slow: slow)
}
expect(resolve(raw) == .smooth(.init(amount: -60, horizontal: false, driveTime: 0.180, mode: .normal)), "default reverse")
var sample = raw
sample.continuous = true
for keys in Modifiers.choices + [Modifiers()] {
    sample.modifiers = keys
    expect(resolve(sample) == .pass, "continuous \(keys.symbols)")
}
sample = raw
sample.phased = true
expect(resolve(sample) == .pass, "scroll or momentum phases")
sample = raw
sample.horizontal = true
expect(resolve(sample) == .pass, "mixed axis")
sample = raw
sample.fixed = 0
sample.lines = 0
expect(resolve(sample) == .pass, "uncertain pixel-only source")
sample = raw
sample.modifiers = [.control, .option]
expect(resolve(sample) == .pass, "unmatched modifier pair")
sample.modifiers = .shift
expect(resolve(sample) == .smooth(.init(amount: -60, horizontal: true, driveTime: 0.180, mode: .normal)), "horizontal")
sample.modifiers = .control
expect(resolve(sample) == .smooth(.init(amount: -180, horizontal: false, driveTime: 0.180, mode: .normal)), "fast")
sample.modifiers = .option
expect(resolve(sample) == .pixels(amount: -5, horizontal: false), "precision")
sample.modifiers = .command
expect(resolve(sample) == .zoom(inward: true), "zoom in")
sample.invertedBySystem = true
expect(resolve(sample) == .zoom(inward: false), "natural scrolling zoom")
prefs.slowPrecision = true
sample = raw
sample.fixed = 1
expect(resolve(sample, slow: true) == .pixels(amount: -5, horizontal: false), "slow single notch")
expect(resolve(sample, slow: false) == resolve(raw), "multiple rapid notches")
prefs.smooth = .off
expect(resolve(raw) == .lines(reverse: true, horizontal: false), "native line scroll")
prefs.reverse = false
expect(resolve(raw) == .lines(reverse: false, horizontal: false), "native direction")
sample.modifiers = .shift
expect(resolve(sample) == .lines(reverse: false, horizontal: true), "native horizontal scroll")
prefs.setModifier(.command, for: .horizontal)
expect(prefs.mode(for: .command) == .horizontal && prefs.mode(for: .shift) == .zoom, "swap occupied keys")
prefs.setModifier([], for: .zoom)
expect(prefs.mode(for: .shift) == nil && prefs.mode(for: []) == nil, "clear binding")
prefs.setModifier([.control, .shift], for: .precision)
expect(prefs.mode(for: [.control, .shift]) == .precision, "combination")
expect(Set(Modifiers.choices).count == 15, "complete selection")
expect(Modifiers(flags: [.maskShift, .maskAlphaShift, .maskNumericPad]) == .shift, "ignore lock bits")

let native = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 1, wheel2: 0, wheel3: 0)!
native.flags = []
expect(WheelSample(native).isWheel, "recognize a CG line wheel")
native.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 1)
expect(resolve(WheelSample(native)) == .pass, "momentum passed through")
native.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
native.setIntegerValueField(.scrollWheelEventScrollPhase, value: 1)
expect(resolve(WheelSample(native)) == .pass, "phased event passed through")
native.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
raw.applyLines(to: native, reverse: true, horizontal: false)
expect(native.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -1, "line negated")
expect(native.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) == -1.5, "fixed negated")
expect(native.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -20, "points negated")
raw.applyLines(to: native, reverse: false, horizontal: true)
expect(native.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 0, "clear vertical line")
expect(native.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) == 0, "clear vertical fixed")
expect(native.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 0, "clear vertical points")
expect(native.getIntegerValueField(.scrollWheelEventDeltaAxis2) == 1, "horizontal lines")
expect(native.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2) == 1.5, "horizontal fixed")
expect(native.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == 20, "horizontal points")
expect(resolve(WheelSample(native)) == .pass, "native horizontal passed through")
let pixel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 5, wheel2: 0, wheel3: 0)!
expect(pixel.getIntegerValueField(.scrollWheelEventIsContinuous) != 0, "synthetic pixels")
expect(resolve(WheelSample(pixel)) == .pass, "CG pixel input passed through")

// 平滑帧不能复用旧指针坐标, 只有即时滚动才修改原事件.
let outputSource = EventOutput.makeSource()
expect(EventOutput.pixels(source: outputSource, amount: 0, horizontal: false, flags: []) == nil,
       "no empty gesture or momentum boundary events")
if let outputSource {
    expect(outputSource.localEventsSuppressionInterval == 0, "no suppression after synthetic events")
    for state: CGEventSuppressionState in [.eventSuppressionStateSuppressionInterval, .eventSuppressionStateRemoteMouseDrag] {
        let allowed = outputSource.getLocalEventsFilterDuringSuppressionState(state)
        expect(allowed.contains(.permitLocalMouseEvents), "mouse input allowed during \(state.rawValue)")
        expect(allowed.contains(.permitLocalKeyboardEvents), "keyboard input allowed during \(state.rawValue)")
        expect(allowed.contains(.permitSystemDefinedEvents), "system input allowed during \(state.rawValue)")
    }
} else if checkDisplay || CommandLine.arguments.contains("--require-source") {
    expect(false, "private event source unavailable in this session")
} else {
    print("SKIP private event-source checks (WindowServer unavailable)")
}
for horizontal in [false, true] {
    let input = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 1, wheel2: 0, wheel3: 0)!
    input.location = CGPoint(x: -12345, y: 23456)
    input.flags = [.maskAlternate, .maskAlphaShift]
    let location = input.location
    let timestamp = input.timestamp
    EventOutput.applyDelta(to: input, units: .pixel, amount: -18, horizontal: horizontal, flags: .maskAlphaShift)
    expect(input.location == location && input.timestamp == timestamp, "preserve in-place wheel position and timestamp")
    expect(input.flags == .maskAlphaShift, "only output flags remain")
    expect(input.getIntegerValueField(.scrollWheelEventIsContinuous) == 1, "in-place pixels")
    expect(input.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == (horizontal ? 0 : -18), "immediate Y")
    expect(input.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == (horizontal ? -18 : 0), "immediate X")
    let frame = EventOutput.pixels(source: outputSource, amount: 21, horizontal: horizontal, flags: [])!
    expect(frame.type == .scrollWheel && frame.location != location, "animated frame independent of old wheel position")
    expect(frame.getIntegerValueField(.eventSourceUserData) == EventOutput.tag, "animation bypasses tap")
    expect(frame.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == (horizontal ? 0 : 21), "smooth Y")
    expect(frame.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == (horizontal ? 21 : 0), "smooth X")
}

for smooth in [Smoothness.normal, .soft] {
    for distance in [-1000, -43, -1, 1, 7, 60, 90, 200, 4096] {
        for frequency in [30, 60, 90, 120, 144, 240] {
            var motion = ScrollStream()
            motion.append(.init(amount: distance, horizontal: false, driveTime: smooth == .soft ? 0.220 : 0.180, mode: smooth), at: 0)
            var sum = 0
            var monotonic = true
            for n in 0...(frequency * 3) {
                let delta = motion.advance(to: Double(n) / Double(frequency))
                sum += delta
                if delta * distance < 0 { monotonic = false }
            }
            expect(sum == distance && monotonic && motion.complete, "motion \(distance) at \(frequency) Hz")
        }
    }
}

func stepFrom(_ value: ScrollResult) -> WheelStep {
    guard case .smooth(let step) = value else { fatalError("Expected smooth step") }
    return step
}
for smooth in [Smoothness.normal, .soft] {
    var cfg = Preferences()
    cfg.smooth = smooth
    var cadence = WheelCadence()
    let single = stepFrom(cadence.resolve(raw, cfg, at: 0))
    let path = ScrollPath(distance: Double(abs(single.amount)), start: 0, driveTime: single.driveTime, mode: smooth)
    print("\(smooth.rawValue) medium: \(abs(single.amount)) px, cruise \(Int(path.cruise*1000)) ms, coast \(Int(path.coast*1000)) ms")
    expect(single.amount == (smooth == .soft ? -90 : -60), "slow detent calibration")
    expect(path.coast > 0.09 && path.cruise > 0.07 && path.duration < 0.5, "two-stage single step")
    let epsilon = 0.00001
    let before = (path.remaining(at: path.cruise - epsilon) - path.remaining(at: path.cruise)) / epsilon
    let after = (path.remaining(at: path.cruise) - path.remaining(at: path.cruise + epsilon)) / epsilon
    expect(abs(before - after) < 0.1, "continuous velocity at start of braking")
    var changedMagnitude = raw
    changedMagnitude.points = 831
    expect(stepFrom(ScrollPolicy.resolve(changedMagnitude, cfg, slow: false)) == single, "avoid double system acceleration")
    var fastStep = single
    for i in 1...4 { fastStep = stepFrom(cadence.resolve(raw, cfg, at: Double(i) * 0.020)) }
    expect(abs(fastStep.amount) > abs(single.amount), "higher cadence increases distance")
    expect(smooth == .normal ? fastStep.driveTime < single.driveTime : fastStep.driveTime == single.driveTime, "profile-specific drive")
    var reverse = raw
    reverse.lines = -1
    reverse.fixed = -1
    reverse.points = -20
    let back = stepFrom(cadence.resolve(reverse, cfg, at: 0.090))
    expect(back.amount == -single.amount, "reset acceleration on reversal")
    expect(stepFrom(cadence.resolve(raw, cfg, at: 2)) == single, "new gesture starts fresh")
    var train = ScrollStream()
    train.append(single, at: 0)
    _ = train.advance(to: 0.033)
    train.append(fastStep, at: 0.035)
    let progress = train.advance(to: 0.045)
    expect(progress < 0 && abs(progress) < 40, "smooth retarget")
    train.append(back, at: 0.046)
    expect(train.advance(to: 0.055) > 0 && train.goal == abs(back.amount), "discard pending movement on reversal")
    var total = 0
    var actual = 0
    train = ScrollStream()
    for i in 0..<150 {
        let t = Double(i) * 0.0191
        train.append(fastStep, at: t)
        total += fastStep.amount
        actual += train.advance(to: t + 0.005)
        actual += train.advance(to: t + 0.015)
    }
    actual += train.advance(to: 6)
    expect(actual == total, "no drift after 150 retargets")
    for speed in [Speed.slow, .medium, .fast] {
        cfg.speed = speed
        let expected: Int
        switch speed {
        case .slow: expected = smooth == .soft ? 60 : 30
        case .medium: expected = smooth == .soft ? 90 : 60
        case .fast: expected = smooth == .soft ? 150 : 120
        }
        var rhythm = WheelCadence()
        let first = stepFrom(rhythm.resolve(raw, cfg, at: 1))
        expect(first.amount == -expected, "first notch for \(smooth.rawValue) / \(speed.rawValue)")
        var burst = ScrollStream()
        var expectedTotal = 0
        var actualTotal = 0
        let gaps = [0.0, 0.108, 0.064, 0.029, 0.024, 0.021, 0.026, 0.040, 0.095]
        var t = 2.0
        for dt in gaps {
            t += dt
            let step = stepFrom(rhythm.resolve(raw, cfg, at: t))
            expectedTotal += step.amount
            burst.append(step, at: t)
            actualTotal += burst.advance(to: t + 1.0/120)
        }
        actualTotal += burst.advance(to: t + 2)
        expect(actualTotal == expectedTotal && burst.complete, "accelerate, release, and stop with exact distance")
        expect(stepFrom(rhythm.resolve(raw, cfg, at: t + 2)) == first, "reset after pause")
        for i in 1...80 {
            let step = stepFrom(rhythm.resolve(raw, cfg, at: t + 2 + Double(i) * 0.002))
            if i == 80 { expect(abs(step.amount) <= 25, "bounded high-resolution wheel input") }
        }
    }
}
// 用相同的刻度和换指间隔比较整次拨动. 首格不可跳页, 其余行程要逐拨增加.
func checkFlicks(_ smooth: Smoothness) {
    var config = Preferences()
    config.smooth = smooth
    let soft = smooth == .soft
    let base = soft ? 90 : 60
    let first = soft ? 690 : 459
    let unlocked = soft ? 2 : 3
    var cadence = WheelCadence()
    var stream = ScrollStream()
    var now = 1.0
    var totals = [Int]()
    var firstNotches = [Int]()
    var delivered = 0
    for stroke in 0..<12 {
        var amount = 0
        for tick in 0..<6 {
            now += tick == 0 ? 0.219 : 0.028
            delivered -= stream.advance(to: now)
            let step = stepFrom(cadence.resolve(raw, config, at: now))
            if tick == 0 { firstNotches.append(-step.amount) }
            amount -= step.amount
            stream.append(step, at: now)
        }
        totals.append(amount)
        if stroke == 7 {
            let distance = totals.reduce(0, +)
            print("\(smooth.rawValue) 连拨 8 次, 共 \(distance) px")
            expect(distance >= (soft ? 23_000 : 11_000), "连拨长页距离")
        }
    }
    expect(firstNotches.allSatisfy { $0 == base }, "每拨首格都能微调")
    expect(totals.prefix(unlocked).allSatisfy { $0 == first }, "保留短程手感")
    for (i, ratio) in [1.33, 2, 3.38, 6.2].enumerated() {
        let actual = Double(totals[unlocked + i] - base) / Double(first - base)
        expect(abs(actual - ratio) < 0.03, "快拨增益 \(ratio)")
    }
    expect(totals[7] > totals[6] && totals[9] == totals[10] && totals[10] == totals[11], "长页加速有上限")
    expect(!stream.complete, "高速时有尚未交付的距离")
    var coast = stream
    delivered -= coast.advance(to: now + (soft ? 0.55 : 0.35))
    expect(coast.complete && delivered == totals.reduce(0, +), "高速滑行及时结束且无位移丢失")

    func after(_ sample: WheelSample, gap: Double) -> ScrollResult {
        var clone = cadence
        return clone.resolve(sample, config, at: now + gap)
    }
    for pause in [0.086, 0.8, 0, -0.1] {
        var clone = stream
        let step = stepFrom(after(raw, gap: pause))
        clone.append(step, at: now + max(0, pause))
        expect(step.amount == -base && clone.goal == base, "降速, 停顿或异常时间戳清除快拨余量")
    }
    var back = raw
    back.fixed = -raw.fixed
    back.points = -raw.points
    back.lines = -raw.lines
    let reversed = stepFrom(after(back, gap: 0.020))
    stream.append(reversed, at: now + 0.020)
    expect(stream.advance(to: now + 0.040) > 0 && stream.goal == base, "反向第一帧立即刹车并改变方向")
    var changed = raw
    changed.modifiers = .control
    let fast = stepFrom(after(changed, gap: 0.020))
    expect(fast.brake && fast.amount == -3 * base, "切换快速键不继承旧增益")
    changed.modifiers = .shift
    let horizontal = stepFrom(after(changed, gap: 0.020))
    expect(horizontal.horizontal && horizontal.amount == -base, "切换水平滚动不继承旧增益")
    changed.modifiers = .command
    expect(after(changed, gap: 0.020) == .zoom(inward: true), "缩放独立")
    changed.modifiers = .option
    var precision = true
    for flick in 0..<12 {
        for tick in 0..<5 {
            let t = now + 0.01 + Double(flick) * 0.3 + Double(tick) * 0.025
            let value = cadence.resolve(changed, config, at: t)
            if value != .pixels(amount: -5, horizontal: false) { precision = false }
        }
    }
    expect(precision, "精准键不累积加速")

    func series(ticks: Int, interval: Double, rest: Double) -> [Int] {
        var rhythm = WheelCadence()
        var t = 0.0
        return (0..<10).map { _ in
            var distance = 0
            for i in 0..<ticks {
                t += i == 0 ? rest : interval
                distance -= stepFrom(rhythm.resolve(raw, config, at: t)).amount
            }
            return distance
        }
    }
    let rapid = series(ticks: 5, interval: 0.025, rest: 0.130)
    expect(rapid.last! > rapid[0] * 8, "识别短暂换指")
    expect(Set(series(ticks: 3, interval: 0.030, rest: 0.290)).count == 1, "阅读时的短拨不累积")
    // 相隔 100ms 的两格短拨仍受三格滑动平均影响. 预热后应稳定在基础速度.
    let pairs = series(ticks: 2, interval: 0.023, rest: 0.100)
    expect(Set(pairs.dropFirst(2)).count == 1 && pairs.max()! < base * 3, "两格短拨不累积")
    expect(Set(series(ticks: 5, interval: 0.105, rest: 0.210)).count == 1, "慢滚不累积")

    // 自由轮连续空转只能达到稳定速度, 不能每过若干格再增加一档.
    var free = WheelCadence()
    var freeStream = ScrollStream()
    var stable = true
    for i in 0..<3000 {
        let t = Double(i) * 0.002
        let step = stepFrom(free.resolve(raw, config, at: t))
        if i > 3 && step.amount != -24 { stable = false }
        freeStream.append(step, at: t)
        _ = freeStream.advance(to: t)
    }
    expect(stable && freeStream.goal - freeStream.sent < 2500, "持续空转不倍增或堆积")
    _ = freeStream.advance(to: 6.7)
    expect(freeStream.complete, "停止空转后无长尾")
}
checkFlicks(.normal)
checkFlicks(.soft)

prefs = Preferences()
for number in [1, 2, 3, 6] {
    expect(Press(number: number, at: 0, prefs: prefs) == nil, "unassigned \(number)")
}
var press = Press(number: 4, at: 1, prefs: prefs)!
expect(press.released(at: 1.349) == .back, "click before threshold")
expect(press.released(at: 1.35) == .missionControl, "exact hold threshold")
expect(press.held() == .missionControl, "held")
expect(press.held() == nil && press.released(at: 1.5) == nil, "no repeated hold or click after hold")
press = Press(number: 5, at: 0, prefs: prefs)!
expect(press.released(at: 0.21) == .forward, "forward")
expect(press.held()?.shortcut == Shortcut(46, .command, "M"), "cmd M")
expect(press.released(at: 2) == nil, "no forward after minimize")
prefs.buttons.removeAll { $0.kind == .hold }
press = Press(number: 4, at: 0, prefs: prefs)!
expect(press.held() == nil && press.released(at: 1) == .back, "click-only binding")
prefs.buttons.append(.init(number: 7, kind: .click, action: .unassigned))
expect(Press(number: 7, at: 0, prefs: prefs) == nil, "empty selection passes through")
prefs.buttons.append(.init(number: 8, kind: .hold, action: .shortcut(.init(12, [.control,.shift], "Q"))))
prefs.setModifier([.control, .option], for: .precision)
let encoded = try JSONEncoder().encode(prefs)
let decoded = try JSONDecoder().decode(Preferences.self, from: encoded)
expect(decoded == prefs, "preferences round trip")
expect(decoded.action(8, .hold)?.title == "⌃⇧Q", "custom shortcut")

// 通过同一入口测试事件分发, 仅在内存中记录结果.
func runLoop(_ seconds: Double) {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
}
func mouse(_ type: CGEventType, button: Int, seconds: Double, location: CGPoint = .zero) -> CGEvent {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: .center)!
    event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button - 1))
    event.timestamp = UInt64((seconds * 1e9).rounded())
    return event
}
// 每次松开时重新读取模拟状态, 检查退出和最小化互斥.
do {
    expect(Action.options.contains(.exitOrMinimize), "conditional action appears in the menu")
    expect(MissionControlState.isOverviewGroup("mc") && MissionControlState.isOverviewGroup("mc.display"),
           "recognize Dock container and WindowManager display")
    expect(!MissionControlState.isOverviewGroup("dock") && !MissionControlState.isOverviewGroup("mc-other"),
           "ordinary system groups do not imply Mission Control")
    var config = Preferences()
    config.addBinding(.init(number: 4, kind: .dragDown, action: .exitOrMinimize))
    config.addBinding(.init(number: 4, kind: .dragUp, action: .missionControl))
    var state = MissionControlState.desktop
    var actions: [Action] = []
    let engine = EventEngine(onAction: { actions.append($0) }, detectOverview: { state })
    engine.preferences = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(config))
    func down(_ t: Double) {
        _ = engine.receive(.otherMouseDown, mouse(.otherMouseDown, button: 4, seconds: t))
    }
    func up(_ t: Double, _ delta: CGFloat = 60) {
        _ = engine.receive(.otherMouseUp, mouse(.otherMouseUp, button: 4, seconds: t, location: CGPoint(x: 10, y: delta)))
    }
    down(1)
    state = .overview
    up(2)
    runLoop(0.10)
    expect(actions == [.shortcut(Shortcut(53, [], "Esc"))], "already open at release sends only Escape")
    actions.removeAll()
    down(3)
    state = .desktop
    up(3.04)
    runLoop(0.10)
    expect(actions == [.minimize] && actions.first?.shortcut == Shortcut(46, .command, "M"), "desktop sends only Cmd-M")
    actions.removeAll()
    state = .unknown
    down(4)
    up(5)
    runLoop(0.08)
    expect(actions.isEmpty, "unreadable host cannot cause an unintended action")
    state = .desktop
    down(6)
    _ = engine.cancelGesture()
    up(6.1)
    runLoop(0.06)
    expect(actions.isEmpty, "Esc cancels conditional gesture")
    down(7)
    up(7.1)
    engine.clearPending()
    runLoop(0.06)
    expect(actions.isEmpty, "pause discards pending action")
    down(8)
    up(8.1)
    down(9)
    up(9.1, -90)
    runLoop(0.06)
    expect(actions == [.missionControl], "upward action invalidates prior lookup")
    actions.removeAll()
    engine.preferences.buttons.removeAll { $0.kind == .dragDown }
    engine.preferences.addBinding(.init(number: 4, kind: .dragDown, action: .minimize))
    state = .overview
    down(10)
    up(10.1)
    expect(actions == [.minimize], "unconditional minimize still has its original behavior")
}

let capture = EventEngine(postFrame: { _ in expect(false, "no system scrolling in capture") })
capture.preferences.buttons = [.init(number: 4, kind: .click, action: .ignore)]
var gestures: [ButtonBinding] = []
var previews: [GestureKind] = []
capture.capture.onPreview = { _, kind in previews.append(kind) }
capture.isCapturePoint = { _ in true }
capture.capture.onGesture = { button, kind in
    let row = ButtonBinding(number: button, kind: kind, action: .unassigned)
    gestures.append(row)
    capture.preferences.addBinding(row)
}
func buttonEvent(_ type: CGEventType, _ button: Int, _ seconds: Double) -> Bool {
    capture.receive(type, mouse(type, button: button, seconds: seconds))
}
expect(!buttonEvent(.otherMouseDown, 4, 1), "capture takes precedence over existing click")
expect(gestures.isEmpty, "not recorded until threshold")
capture.isCapturePoint = { _ in false }
expect(!buttonEvent(.otherMouseDragged, 4, 1.1), "stay in capture if pointer leaves")
runLoop(0.43)
expect(gestures.isEmpty && previews == [.click, .hold], "hold only previews before release")
expect(!buttonEvent(.otherMouseUp, 4, 1.6) && gestures.count == 1, "commit once on release")
expect(gestures.first?.kind == .hold && gestures.first?.number == 4, "record correct hold on release")
expect(capture.preferences.buttons.count == 2, "add missing press without replacing click")
expect(capture.preferences.action(4, .click) == .ignore, "preserve existing action")
capture.isCapturePoint = { _ in true }
_ = buttonEvent(.otherMouseDown, 4, 2)
_ = buttonEvent(.otherMouseUp, 4, 2.35)
expect(gestures.last?.kind == .hold && gestures.count == 2, "late timer released at threshold")
expect(capture.preferences.buttons.count == 2, "no duplicate binding")
_ = buttonEvent(.otherMouseDown, 5, 3)
_ = buttonEvent(.otherMouseUp, 5, 3.08)
expect(gestures.last?.number == 5 && gestures.last?.kind == .click, "quick press recorded as click")
_ = buttonEvent(.otherMouseDown, 5, 4)
capture.clearPending()
runLoop(0.38)
expect(gestures.count == 3, "cancel pressed button and timeout")

// 录入与执行使用相同的时间戳, 便于核对边界.
var applied: [Action] = []
var recorded: [GestureKind] = []
let triggerEngine = EventEngine(onAction: { applied.append($0) })
let recordEngine = EventEngine(onAction: { _ in expect(false, "never run a binding while recording") })
recordEngine.isCapturePoint = { _ in true }
recordEngine.capture.onGesture = { _, kind in recorded.append(kind) }
func driveBoth(_ type: CGEventType, at seconds: Double) {
    for handler in [recordEngine, triggerEngine] {
        _ = handler.receive(type, mouse(type, button: 4, seconds: seconds))
    }
}
var timing = Preferences()
expect(timing.holdMilliseconds == 350, "unchanged default hold time")
timing.holdMilliseconds = 180
expect(timing.holdMilliseconds == 200, "hold time lower bound")
timing.holdMilliseconds = 2090
expect(timing.holdMilliseconds == 2000, "hold time upper bound")
expect(Preferences.holdRange == 200...2000 && Preferences.holdStep == 50, "hold slider range and step")
for ms in stride(from: 200, through: 2000, by: 50) {
    timing.holdMilliseconds = Double(ms)
    let saved = try JSONEncoder().encode(timing)
    let restored = try JSONDecoder().decode(Preferences.self, from: saved)
    expect(restored.holdMilliseconds == Double(ms) && restored.holdTime == Double(ms) / 1000,
           "persist hold interval at \(ms) ms")
    triggerEngine.preferences = restored
    recordEngine.preferences = restored
    for early in [true, false] {
        applied.removeAll()
        recorded.removeAll()
        driveBoth(.otherMouseDown, at: 10.123)
        driveBoth(.otherMouseUp, at: Double(10123 + ms - (early ? 1 : 0)) / 1000)
        expect(applied == [early ? .back : .missionControl] && recorded == [early ? .click : .hold],
               "capture and trigger agree at \(ms) ms, early=\(early)")
    }
}
// 覆盖真实计时器, 包括一直不松键的情形.
for ms in [200.0, 900.0, 2000.0] {
    timing.holdMilliseconds = ms
    triggerEngine.preferences = timing
    recordEngine.preferences = timing
    applied.removeAll()
    recorded.removeAll()
    driveBoth(.otherMouseDown, at: 20)
    runLoop(timing.holdTime - 0.08)
    expect(applied.isEmpty && recorded.isEmpty, "neither timer fires early at \(ms) ms")
    runLoop(0.16)
    expect(applied == [.missionControl] && recorded.isEmpty, "plain hold triggers but recording awaits release at \(ms) ms")
    driveBoth(.otherMouseUp, at: 20.1 + timing.holdTime)
    expect(applied.count == 1 && recorded == [.hold], "release commits recording once at \(ms) ms")
}

// Quartz 位移以按下位置为起点.
do {
    let origin = CGPoint(x: -260, y: 710)
    let motion = ButtonMotion(origin: origin)
    func at(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: origin.x + dx, y: origin.y + dy) }
    expect(motion.direction(at: at(11.9, -11.9)) == nil, "small diagonal shake stays inside dead zone")
    expect(motion.direction(at: at(12, -12)) == .dragRight, "horizontal wins on an exact tie at threshold")
    expect(motion.direction(at: at(-12, 9)) == .dragLeft, "inclusive threshold for a left drag")
    expect(motion.direction(at: at(-11, 12)) == .dragDown, "Quartz y increases downward")
    expect(motion.direction(at: at(700, -810)) == .dragUp, "supports crossing the screen origin")
    let choices: [(GestureKind, CGPoint, Action)] = [
        (.dragUp, at(39, -40), .previousTab), (.dragDown, at(-35, 70), .nextTab),
        (.dragLeft, at(-200, 31), .minimize), (.dragRight, at(84, -5), .shortcut(.init(12, .option, "Q")))
    ]
    var config = Preferences()
    config.holdMilliseconds = 200
    for (kind, _, action) in choices.reversed() {
        config.addBinding(.init(number: 4, kind: kind, action: action))
        config.addBinding(.init(number: 4, kind: kind, action: .ignore))
    }
    expect(config.buttons.filter { $0.number == 4 }.map(\.kind) == GestureKind.allCases, "six distinct bindings in stable order")
    expect(Set(config.buttons.map(\.id)).count == 8, "no id collisions across buttons")
    let data = try JSONEncoder().encode(config)
    let restored = try JSONDecoder().decode(Preferences.self, from: data)
    expect(restored == config, "drag actions including keyboard shortcut persist")
    var actions: [Action] = []
    var captures: [GestureKind] = []
    var preview: [GestureKind] = []
    var cancelledCapture = 0
    let runtime = EventEngine(onAction: { actions.append($0) })
    let recorder = EventEngine(onAction: { _ in expect(false, "capture must not execute any action") })
    runtime.preferences = restored
    recorder.preferences = restored
    recorder.isCapturePoint = { $0 == origin }
    recorder.capture.onGesture = { _, kind in captures.append(kind) }
    recorder.capture.onPreview = { _, kind in preview.append(kind) }
    recorder.capture.onCancel = { cancelledCapture += 1 }
    func feed(_ type: CGEventType, _ point: CGPoint, _ seconds: Double, button: Int = 4) {
        for target in [runtime, recorder] {
            expect(!target.receive(type, mouse(type, button: button, seconds: seconds, location: point)), "own the whole gesture")
        }
    }
    for (kind, end, action) in choices {
        actions.removeAll()
        captures.removeAll()
        feed(.otherMouseDown, origin, 1)
        feed(.otherMouseDragged, at(-110, 10), 1.1)
        feed(.otherMouseDragged, at(0, -30), 1.15)
        expect(preview.last == .dragUp && actions.isEmpty && captures.isEmpty, "redirect a drag before release")
        feed(.otherMouseUp, end, 1.16)
        expect(captures == [kind] && actions == [action], "up decides \(kind) even when the last drag event differs")
    }
    actions.removeAll()
    captures.removeAll()
    feed(.otherMouseDown, origin, 2)
    runLoop(0.26)
    expect(actions.isEmpty && captures.isEmpty && preview.last == .hold, "no early hold when later movement is possible")
    feed(.otherMouseDragged, at(44, -65), 2.3)
    expect(preview.last == .dragUp && actions.isEmpty && captures.isEmpty, "drag can replace hold preview")
    feed(.otherMouseUp, at(-80, -65), 2.35)
    expect(actions == [.minimize] && captures == [.dragLeft], "only final dominant direction runs once")
    feed(.otherMouseDown, origin, 3)
    feed(.otherMouseUp, at(2, -1), 3.19)
    feed(.otherMouseDown, origin, 4)
    feed(.otherMouseUp, at(2, -1), 4.2)
    expect(actions == [.minimize, .back, .missionControl] && captures == [.dragLeft, .click, .hold], "stationary click and hold preserved")
    actions.removeAll()
    captures.removeAll()
    for target in [runtime, recorder] { expect(!target.cancelGesture(), "idle Esc passes through") }
    feed(.otherMouseDown, origin, 5)
    feed(.otherMouseDragged, at(34, 45), 5.1)
    runLoop(0.23)
    for target in [runtime, recorder] {
        expect(target.cancelGesture(), "Esc consumes pending gesture after hold time")
        expect(!target.cancelGesture(), "one cancellation is sufficient")
    }
    feed(.otherMouseDragged, at(-90, 0), 5.4)
    feed(.otherMouseUp, at(-90, 0), 5.5)
    expect(actions.isEmpty && captures.isEmpty && cancelledCapture == 1, "Esc discards the rest of the drag and release")
    feed(.otherMouseDown, origin, 6)
    feed(.otherMouseUp, at(30, 60), 6.02)
    expect(actions == [.nextTab] && captures == [.dragDown], "next press works with only down and up")
    actions.removeAll()
    captures.removeAll()
    feed(.otherMouseDown, origin, 7, button: 5)
    for target in [runtime, recorder] { expect(target.cancelGesture(), "Esc before plain hold cancels timer") }
    runLoop(0.25)
    feed(.otherMouseUp, origin, 7.26, button: 5)
    expect(actions.isEmpty && captures.isEmpty, "no timer action or release click after Esc")
    runtime.preferences.buttons.removeAll { $0.kind == .dragRight }
    feed(.otherMouseDown, origin, 8)
    feed(.otherMouseUp, at(50, 15), 9)
    expect(actions.isEmpty && captures == [.dragRight], "unbound direction cannot cause a long press")
    feed(.otherMouseDown, origin, 10)
    runtime.preferences = Preferences()
    feed(.otherMouseUp, at(0, -12), 10.1)
    expect(actions == [.previousTab], "in-flight press keeps original mappings")
    // 同时取消多个按键时, 未绑定键仍应放行.
    actions.removeAll()
    runtime.preferences = restored
    runtime.isCapturePoint = { $0 == origin }
    let other = at(200, 300)
    _ = runtime.receive(.otherMouseDown, mouse(.otherMouseDown, button: 4, seconds: 11, location: other))
    _ = runtime.receive(.otherMouseDown, mouse(.otherMouseDown, button: 5, seconds: 11, location: origin))
    expect(runtime.cancelGesture() && runtime.capture.isEmpty, "Esc clears two simultaneous buttons")
    expect(runtime.receive(.otherMouseDown, mouse(.otherMouseDown, button: 8, seconds: 11.01, location: other)), "unbound down passes through")
    expect(runtime.receive(.otherMouseUp, mouse(.otherMouseUp, button: 8, seconds: 11.04, location: other)), "unbound up passes through")
    for n in [4, 5] {
        expect(!runtime.receive(.otherMouseUp, mouse(.otherMouseUp, button: n, seconds: 12, location: at(0, -120))), "cancelled button up remains consumed")
    }
    expect(actions.isEmpty, "multiple cancelled buttons fire nothing")
    _ = runtime.receive(.otherMouseDown, mouse(.otherMouseDown, button: 4, seconds: 13, location: other))
    _ = runtime.cancelGesture()
    _ = runtime.receive(.otherMouseDown, mouse(.otherMouseDown, button: 4, seconds: 14, location: other))
    _ = runtime.receive(.otherMouseUp, mouse(.otherMouseUp, button: 4, seconds: 14.1, location: other))
    expect(actions == [.back], "new down recovers even if cancelled up never arrived")
    var onlyDrag = Preferences()
    onlyDrag.buttons = [.init(number: 3, kind: .dragRight, action: .unassigned)]
    expect(Press(number: 3, at: 0, prefs: onlyDrag) == nil, "unfinished drag binding passes through")
    onlyDrag.buttons[0].action = .back
    let middle = Press(number: 3, at: 0, prefs: onlyDrag)!
    expect(middle.released(at: 1) == nil && middle.released(at: 1, location: CGPoint(x: 50, y: 1)) == .back, "drag-only middle button")
}

// 仅在测试进程中验证临时 Esc 注册和事件通知.
func checkEscapeHotKey() {
    var fired: [Action] = []
    let target = EventEngine(onAction: { fired.append($0) })
    target.preferences.addBinding(.init(number: 4, kind: .dragUp, action: .nextTab))
    var cancellations = 0
    let escape = GestureEscape {
        cancellations += 1
        target.cancelGesture()
    }
    defer { escape.disarm() }
    func notify(_ id: EventHotKeyID) -> Bool {
        var event: EventRef?
        guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                          GetCurrentEventTime(), EventAttributes(kEventAttributeNone), &event) == noErr,
              let event else { return false }
        defer { ReleaseEvent(event) }
        var value = id
        guard SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                MemoryLayout<EventHotKeyID>.size, &value) == noErr else { return false }
        return SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr
    }
    _ = target.receive(.otherMouseDown, mouse(.otherMouseDown, button: 4, seconds: 0))
    escape.arm()
    guard let old = escape.registeredID else {
        print("Esc shortcut unavailable. The per-key fallback is active.")
        return
    }
    escape.disarm()
    expect(escape.registeredID == nil, "Esc unregistered between gestures")
    escape.arm()
    guard let current = escape.registeredID else { expect(false, "Esc re-registration"); return }
    expect(notify(old) && cancellations == 0, "ignore previously queued Esc from last press")
    expect(notify(current) && cancellations == 1, "Esc hotkey reaches the gesture engine")
    escape.disarm()
    _ = target.receive(.otherMouseUp, mouse(.otherMouseUp, button: 4, seconds: 0.8, location: CGPoint(x: 0, y: -80)))
    expect(fired.isEmpty, "no mouse action after carbon Esc callback")
    print("Esc shortcut registered, callback verified and released")
}

if checkEscape { checkEscapeHotKey() }

// 隐藏窗口使用真实录入视图和独立的内存配置.
private final class TestDefaults: UserDefaults {
    private var stored: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { stored[key] }
    override func stringArray(forKey key: String) -> [String]? { stored[key] as? [String] }
    override func data(forKey key: String) -> Data? { stored[key] as? Data }
    override func bool(forKey key: String) -> Bool { stored[key] as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) { stored[key] = value }
}

// 逐个测试开关组合, 禁用模块不能吞掉其他程序的输入.
func checkCombination() {
    for raw in 0...7 {
        let enabled = Modules(rawValue: raw)
        var types = Set<UInt32>()
        if enabled.contains(.buttons) {
            types.formUnion([CGEventType.otherMouseDown, .otherMouseUp, .otherMouseDragged].map(\.rawValue))
        }
        if enabled.contains(.scroll) { types.insert(CGEventType.scrollWheel.rawValue) }
        if enabled.contains(.dock) {
            types.formUnion([CGEventType.leftMouseDown, .leftMouseUp, .leftMouseDragged].map(\.rawValue))
        }
        expect(Set(enabled.eventTypes.map(\.rawValue)) == types, "only selected event types \(raw)")
        expect(enabled.available(enabled: false, authorized: true, conflicts: []).isEmpty, "master off")
        expect(enabled.available(enabled: true, authorized: false, conflicts: []).isEmpty, "no accessibility grant")
        expect(enabled.available(enabled: true, authorized: true, conflicts: .mouse) == enabled.intersection(.dock), "MacMouse overlap")
        expect(enabled.available(enabled: true, authorized: true, conflicts: .dock) == enabled.intersection(.mouse), "DockFold overlap")
        expect(enabled.available(enabled: true, authorized: true, conflicts: .all).isEmpty, "both old apps active")
        expect(enabled.available(enabled: true, authorized: true, conflicts: []) == enabled, "no overlap")
        var received: [Action] = []
        let engine = EventEngine(modules: enabled, onAction: { received.append($0) }, terminalAt: { _ in false }, postFrame: { _ in expect(false, "no animated frame") })
        engine.preferences.smooth = .off
        let plain = notch(1)
        let before = plain.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        expect(engine.receive(.scrollWheel, plain), "pass original line event")
        expect(plain.getIntegerValueField(.scrollWheelEventDeltaAxis1) == (enabled.contains(.scroll) ? -before : before), "reverse once when selected")
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            expect(engine.receive(type, mouse(type, button: 4, seconds: 1)) != enabled.contains(.buttons), "auxiliary button dispatch")
        }
        expect(received == (enabled.contains(.buttons) ? [.back] : []), "do not deliver disabled actions")
        for type in [CGEventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            expect(engine.receive(type, mouse(type, button: 1, seconds: 2)), "left clicks always pass")
        }
        engine.clearPending()
    }
}

func checkImports() throws {
    let store = TestDefaults()
    var old = Preferences()
    old.holdMilliseconds = 300
    old.smooth = .soft
    old.setModifier([.option, .control], for: .fast)
    old.addBinding(.init(number: 4, kind: .dragDown, action: .exitOrMinimize))
    let original = try JSONEncoder().encode(old)
    Migration.run(in: store) { host in
        host == .mouse ? [Migration.mouseKey: original, "enabled": true, "menu": false, "extra": true] : ["paused": false]
    }
    let new = Model(defaults: store)
    expect(new.preferences == old && new.modules == .all && new.enabled && !new.menuVisible, "import all mouse preferences and Dock enablement")
    expect(store.object(forKey: "extra") == nil && store.data(forKey: Migration.mouseKey) == original, "only copy recognized keys")
    expect(new.imported == ["MacMouse", "DockFold"], "account for both sources")
    new.preferences.smooth = .normal
    new.setModule(.dock, to: false)
    new.setModule(.scroll, to: false)
    new.pause()
    Migration.run(in: store) { _ in expect(false, "never query old settings twice"); return nil }
    let reopened = Model(defaults: store)
    expect(reopened.modules == .buttons && !reopened.enabled && reopened.preferences.smooth == .normal, "persist master and module choices independently")
    for m in [true, false] {
        for d in [true, false] {
            let copy = TestDefaults()
            Migration.run(in: copy) { host in host == .mouse ? ["enabled": m] : ["paused": !d] }
            let result = Model(defaults: copy)
            expect(result.modules.contains(.mouse) == m && result.modules.contains(.dock) == d &&
                   result.enabled == (m || d), "respect previous pause state")
        }
    }
    let empty = TestDefaults()
    Migration.run(in: empty) { _ in nil }
    let clean = Model(defaults: empty)
    expect(clean.enabled && clean.menuVisible && clean.modules == .all && clean.preferences == Preferences(), "clean setup")
    let corrupt = TestDefaults()
    Migration.run(in: corrupt) { _ in [Migration.mouseKey: Data([0])] }
    expect(corrupt.bool(forKey: "importWarning") && corrupt.data(forKey: Migration.mouseKey) == nil, "bad legacy data fails safely")
    // 对照本机源数据时仅比较内存值, 不输出用户的快捷键.
    if CommandLine.arguments.contains("--check-import") {
        let live = TestDefaults()
        Migration.run(in: live)
        let original = UserDefaults.standard.persistentDomain(forName: LegacyApp.mouse.rawValue)?[Migration.mouseKey] as? Data
        let source = try original.map { try JSONDecoder().decode(Preferences.self, from: $0) }
        let result = Model(defaults: live)
        expect(source != nil && result.preferences == source, "real saved mouse configuration matches")
        expect(result.imported.count == 2, "both legacy domains read")
        print("Local import:", result.imported, "bindings", result.preferences.buttons.count, "hold", Int(result.preferences.holdMilliseconds))
    }
}
checkCombination()
try checkImports()

func checkSettingsCapture() {
    let defaults = TestDefaults()
    let model = Model(defaults: defaults)
    model.panel = .buttons
    let host = NSHostingView(rootView: MainView(model: model))
    host.safeAreaRegions = []
    host.sizingOptions = []
    let frame = NSRect(origin: .zero, size: MainView.size)
    let window = SettingsWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.model = model
    model.window = window
    window.contentView = host
    defer { model.engine.clearPending(); window.contentView = nil }
    host.layoutSubtreeIfNeeded()
    runLoop(0.06)
    let pad = model.captureFrame
    guard !pad.isNull, !pad.isEmpty else { expect(false, "recording pad geometry measured"); return }
    expect(host.frame.size == MainView.size && host.bounds.contains(pad), "capture pad inside full sized window")
    expect(pad.minX > 192 && pad.height == 88, "sidebar excluded from the capture pad")
    let origin = NSPoint(x: pad.midX, y: host.frame.maxY - pad.midY)
    func feed(_ type: NSEvent.EventType, _ dx: CGFloat, _ dy: CGFloat, _ seconds: Double, button: Int = 3) {
        let point = NSPoint(x: origin.x + dx, y: origin.y + dy)
        let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: seconds,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                       clickCount: 1, pressure: 1)!
        // 系统构造的事件默认编号为 0, 测试时需保留坐标并修正按键编号.
        let quartz = event.cgEvent!
        quartz.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button - 1))
        let input = NSEvent(cgEvent: quartz)!
        expect(input.buttonNumber + 1 == button && input.locationInWindow == point, "auxiliary test event geometry")
        window.sendEvent(input)
    }
    let original = model.preferences
    feed(.otherMouseDown, 0, 0, 1)
    expect(model.capturePending?.number == 3 && model.capturePending?.kind == .click, "middle mouse press in actual pad")
    feed(.otherMouseDragged, 4, 85, 1.2)
    expect(model.capturePending?.kind == .dragUp && model.preferences == original, "AppKit upward drag previews outside the pad")
    let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1.25,
                               windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                               charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: GestureEscape.key)!
    window.sendEvent(esc)
    expect(model.capturePending == nil && defaults.data(forKey: "settings.v1") == nil, "local Esc never saves a binding")
    feed(.otherMouseDragged, 30, -90, 1.4)
    feed(.otherMouseUp, 100, 12, 1.5)
    expect(model.preferences == original && model.focusedBinding == nil, "no phantom recording after local Esc")
    feed(.otherMouseDown, 0, 0, 2)
    feed(.otherMouseDragged, 20, -90, 2.1)
    expect(model.capturePending?.kind == .dragDown, "new local press after Esc")
    feed(.otherMouseUp, -120, -50, 2.2)
    let left = ButtonBinding(number: 3, kind: .dragLeft, action: .unassigned)
    expect(model.preferences.buttons.first == left && model.focusedBinding == left.id, "release redirects and focuses new row")
    model.setAction(.previousTab, for: left.id)
    let reread = Model(defaults: defaults)
    expect(reread.preferences.action(3, .dragLeft) == .previousTab, "customized action loads in a fresh model")
    feed(.otherMouseDown, 0, 0, 3)
    feed(.otherMouseUp, -30, 5, 3.1)
    expect(model.preferences == reread.preferences, "repeating a binding retains the saved action")
    feed(.otherMouseDown, 0, 0, 4)
    model.panel = .scroll
    feed(.otherMouseUp, 0, -100, 4.6)
    expect(model.capturePending == nil && model.preferences == reread.preferences, "leaving panel cancels capture")
    model.panel = .buttons
    model.preferences.holdMilliseconds = 300
    host.layoutSubtreeIfNeeded()
    runLoop(0.06)
    for button in [4, 5] {
        let before = model.preferences
        feed(.otherMouseDown, 0, 0, 5, button: button)
        feed(.otherMouseDragged, 60, 20, 5.4, button: button)
        expect(model.capturePending?.number == button && model.capturePending?.kind == .dragRight, "side-button preview after 300 ms")
        window.sendEvent(esc)
        feed(.otherMouseUp, 0, -60, 5.6, button: button)
        expect(model.preferences == before && model.capturePending == nil, "side-button Esc cancels without editing existing click/hold")
        for (kind, dx, dy): (GestureKind, CGFloat, CGFloat) in [
            (.dragRight, 90, 0), (.dragDown, 0, -80), (.dragLeft, -40, 0), (.dragUp, 3, 20)
        ] {
            feed(.otherMouseDown, 0, 0, 6, button: button)
            feed(.otherMouseUp, dx, dy, 6.4, button: button)
            let row = ButtonBinding(number: button, kind: kind, action: .unassigned)
            expect(model.preferences.buttons.contains(row) && model.focusedBinding == row.id, "side-button pad records \(kind) for \(button)")
            model.setAction(.nextTab, for: row.id)
            runLoop(0.02)
        }
        expect(model.preferences.action(button, .click) == before.action(button, .click) &&
               model.preferences.action(button, .hold) == before.action(button, .hold), "existing side actions preserved")
    }
    expect(Model(defaults: defaults).preferences == model.preferences, "reload both side buttons with all four directions")
}

// 不触碰用户窗口. 使用隐藏 AppKit 窗口记录实际派发线程和调用次数.
private final class DockProbeWindow: NSWindow {
    var calls = 0
    override func miniaturize(_ sender: Any?) {
        expect(Thread.isMainThread, "local minimize must run on the main thread")
        calls += 1
    }
}

@MainActor
private func checkLocalDock() {
    let win = DockProbeWindow(contentRect: NSRect(x: 0, y: 0, width: 220, height: 120),
                             styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false)
    let process = getpid()
    let icon = CGPoint(x: 450, y: 660)
    let screens = [CGRect(x: 0, y: 0, width: 1200, height: 700)]
    var click = DockClick(pid: process, point: icon, flags: [], time: 1, screens: screens)!
    expect(WindowSession(NSRunningApplication.current) == nil, "own process cannot create AX window session")
    var focused: NSWindow? = win
    let windows = DockWindows(localWindow: { focused })
    let ownURL = Bundle.main.bundleURL
    expect(windows.target(for: click, icon: ownURL) == nil, "already minimized or no window on down")
    click.localWindow = win.windowNumber
    expect(windows.target(for: click, icon: ownURL.appendingPathComponent("Different.app")) == nil, "wrong icon cannot minimize")
    let monitor = ClickMonitor<DockTarget>(capture: { event in
        windows.target(for: event, icon: ownURL)
    }, accepts: DockWindows.accepts, apply: windows.apply)
    func press(_ input: DockClick) {
        monitor.begin(input)
        monitor.end(icon, flags: [], at: 1.07, front: process)
    }
    press(click)
    runLoop(0.16)
    expect(win.calls == 1, "current app click reaches native minimize exactly once")
    press(click)
    focused = nil
    runLoop(0.15)
    expect(win.calls == 1, "changed focus cancels pending local action")
    focused = win
    var wrongNumber = click
    wrongNumber.localWindow = win.windowNumber + 1
    press(wrongNumber)
    runLoop(0.15)
    expect(win.calls == 1, "do not minimize a replacement window")
    press(click)
    runLoop(0.025)
    monitor.cancel()
    runLoop(0.12)
    expect(win.calls == 1, "disable pending click before main thread executes it")
    press(click)
    runLoop(0.16)
    expect(win.calls == 2, "next click succeeds after cancellation")
}

if checkDisplay {
    checkSettingsCapture()
    MainActor.assumeIsolated { checkLocalDock() }
}

// 检查发送前的原始数据和 AppKit 解读结果.
func notch(_ points: Int64) -> CGEvent {
    let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                        wheel1: points > 0 ? 1 : -1, wheel2: 0, wheel3: 0)!
    event.flags = []
    event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: points)
    return event
}

// 先认指针下的窗口. 即使终端不在最前, 也不应把浏览器的惯性发给它.
func checkTerminalTarget() {
    let target = TerminalTarget()
    var reads = 0
    func lookup(_ id: CGWindowID) -> String? {
        reads += 1
        switch id {
        case 10: return "com.apple.Terminal"
        case 20: return "com.apple.Safari"
        case 30: return "com.googlecode.iterm2"
        default: return nil
        }
    }
    expect(target.matches(window: 10, at: 1, owner: lookup, fallback: false), "后台终端按行")
    expect(target.matches(window: 10, at: 1.02, owner: lookup, fallback: false) && reads == 1, "同窗复用判断")
    expect(!target.matches(window: 20, at: 1.03, owner: lookup, fallback: true), "终端前台不影响后台网页")
    expect(!target.matches(window: 30, at: 1.04, owner: lookup, fallback: true), "不扩大到第三方终端")
    expect(target.matches(window: 0, at: 1.05, owner: lookup, fallback: true), "无窗口号时使用前台")
    expect(!target.matches(window: -1, at: 1.06, owner: lookup, fallback: false), "无效窗口号安全回退")
    expect(target.matches(window: 40, at: 1.07, owner: lookup, fallback: true), "无法确定归属时回退")
    expect(target.matches(window: 30, at: 2, owner: { _ in "com.apple.Terminal" }, fallback: false), "窗口号重用")
    if checkDisplay {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        // 从未注册的窗口不在 WindowServer 列表中. 透明且忽略鼠标, 不干扰用户输入.
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        runLoop(0.045)
        if let number = CGWindowID(exactly: window.windowNumber), number != kCGNullWindowID {
            expect(TerminalTarget.ownerPID(number) == getpid(), "隐藏窗口可用真实窗口号查到测试进程")
        } else { expect(false, "测试窗口需要有效编号") }
    }
}

func checkTerminalScroll() {
    var terminal = true
    var hits = 0
    var frames = 0
    var checkedPoint = CGPoint.zero
    let engine = EventEngine(terminalAt: { point in
        hits += 1
        checkedPoint = point
        return terminal
    }, postFrame: { _ in frames += 1 })
    let y: CGEventField = .scrollWheelEventDeltaAxis1
    let x: CGEventField = .scrollWheelEventDeltaAxis2
    for profile in [Smoothness.off, .normal, .soft] {
        engine.preferences.smooth = profile
        for reverse in [true, false] {
            engine.preferences.reverse = reverse
            for sign: Int64 in [1, -1] {
                let event = notch(230 * sign)
                event.location = CGPoint(x: -603, y: 412)
                event.timestamp = 3_000_000_001
                event.flags = .maskAlphaShift
                event.setIntegerValueField(y, value: 6 * sign)
                event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(sign) * 8.75)
                let amount = (reverse ? -sign : sign) * 5
                expect(engine.receive(.scrollWheel, event), "原事件原位通过")
                expect(checkedPoint == event.location && checkedPoint == CGPoint(x: -603, y: 412) &&
                       event.timestamp == 3_000_000_001 && event.flags == .maskAlphaShift, "按原坐标判断且保留原时间与锁定键")
                let appEvent = NSEvent(cgEvent: event)
                expect(event.getIntegerValueField(y) == amount && event.getIntegerValueField(x) == 0 &&
                       event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) == Double(amount) &&
                       event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 10 * amount,
                       "清除系统放大的行数, 定点数与像素数")
                expect(appEvent?.hasPreciseScrollingDeltas == false && appEvent?.scrollingDeltaY == CGFloat(amount) &&
                       appEvent?.deltaY == CGFloat(amount) && appEvent?.phase.isEmpty == true &&
                       appEvent?.momentumPhase.isEmpty == true, "AppKit 收到一个按行事件")
            }
        }
    }
    engine.preferences = Preferences()
    engine.preferences.smooth = .soft
    var consistent = true
    for i in 0..<120 {
        let event = notch(980)
        event.timestamp = 4_000_000_000 + UInt64(i / 6) * 359_000_000 + UInt64(i % 6) * 28_000_000
        if !engine.receive(.scrollWheel, event) || event.getIntegerValueField(y) != -5 { consistent = false }
    }
    expect(consistent && frames == 0 && !engine.usesDisplayLink, "终端连续快拨不会叠加或分帧")
    for (flags, dy, dx): (CGEventFlags, Int64, Int64) in [
        (.maskControl, -10, 0), (.maskAlternate, -1, 0), (.maskShift, 0, -1)
    ] {
        let event = notch(82)
        event.flags = [flags, .maskAlphaShift]
        expect(engine.receive(.scrollWheel, event) && event.getIntegerValueField(y) == dy &&
               event.getIntegerValueField(x) == dx && event.flags == .maskAlphaShift,
               "终端修饰键按行映射且只移除已使用的标记")
        let appEvent = NSEvent(cgEvent: event)
        expect(appEvent?.hasPreciseScrollingDeltas == false && appEvent?.scrollingDeltaY == CGFloat(dy) &&
               appEvent?.scrollingDeltaX == CGFloat(dx), "AppKit 识别快速, 精准和水平步长")
    }
    engine.preferences.setModifier(.option, for: .fast)
    let custom = notch(-82)
    custom.flags = .maskAlternate
    expect(engine.receive(.scrollWheel, custom) && custom.getIntegerValueField(y) == 10, "自定义快速键")
    let swapped = notch(-82)
    swapped.flags = .maskControl
    expect(engine.receive(.scrollWheel, swapped) && swapped.getIntegerValueField(y) == 1, "交换后的精准键仍为 1 行")
    var zoom = raw
    zoom.modifiers = .command
    expect(ScrollPolicy.resolve(zoom, engine.preferences, slow: false, byLine: true) == .zoom(inward: true),
           "原缩放绑定不变")
    let other = notch(82)
    other.flags = [.maskCommand, .maskShift]
    expect(engine.receive(.scrollWheel, other) && other.flags == [.maskCommand, .maskShift] &&
           other.getIntegerValueField(y) == 1 && other.getIntegerValueField(x) == 0 &&
           other.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 82, "未绑定组合原样通过")
    let oldHits = hits
    let trackpad = pixel.copy()!
    trackpad.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 1)
    let mixed = notch(82)
    mixed.setIntegerValueField(x, value: 1)
    let unknown = notch(82)
    unknown.setIntegerValueField(y, value: 0)
    unknown.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
    for event in [trackpad, mixed, unknown] {
        let saved = WheelSample(event)
        expect(engine.receive(.scrollWheel, event) && hits == oldHits &&
               WheelSample(event).signedPoints == saved.signedPoints, "触控板, 混合轴和未知事件直接放行")
    }
    runLoop(0.04)
    expect(frames == 0, "终端不补发惯性滚动")
    if outputSource != nil {
        terminal = false
        expect(!engine.receive(.scrollWheel, notch(82)), "网页仍启用平滑")
        runLoop(0.06)
        let before = frames
        terminal = true
        runLoop(0.12)
        expect(before > 0 && frames == before && !engine.usesDisplayLink, "指针移入终端立即停止网页惯性")
        terminal = false
        _ = engine.receive(.scrollWheel, notch(82))
        terminal = true
        let stop = notch(82)
        expect(engine.receive(.scrollWheel, stop) && stop.getIntegerValueField(y) == -5, "切换窗口后首格不继承快拨")
        runLoop(0.06)
        expect(frames == before, "终端实格也能取消尚未输出的帧")
    }
    engine.clearPending()
}
checkTerminalTarget()
checkTerminalScroll()

// 隐藏视图允许回弹, 验证实际边缘位移.
final class EdgeDocument: NSView {
    override class var isCompatibleWithResponsiveScrolling: Bool { false }
}

func checkSoftEdge(_ frames: [CGEvent], towardTop: Bool) {
    guard checkDisplay else { return }
    let rect = NSRect(x: 0, y: 0, width: 320, height: 220)
    let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: true)
    let scroll = NSScrollView(frame: rect)
    scroll.verticalScrollElasticity = .allowed
    let document = EdgeDocument(frame: NSRect(x: 0, y: 0, width: rect.width, height: 1020))
    scroll.documentView = document
    window.contentView = scroll
    defer { window.contentView = nil }
    scroll.layoutSubtreeIfNeeded()
    let clip = scroll.contentView
    let maximum = document.bounds.height - clip.bounds.height
    let limit = towardTop ? maximum : 0
    let start = limit + (towardTop ? -16 : 16)
    clip.scroll(to: CGPoint(x: 0, y: start))
    expect(clip.bounds.minY == start, "start inside the document")
    var overshoot: CGFloat = 0
    func sampleBounds() {
        let y = clip.bounds.minY
        overshoot = max(overshoot, -y, y - maximum)
    }
    for _ in 0..<2 { // 靠近边缘后继续同向滚动.
        for frame in frames {
            guard let event = NSEvent(cgEvent: frame) else { continue }
            scroll.scrollWheel(with: event)
            sampleBounds()
            // 等待 AppKit 应用可能延后的滚动位移.
            runLoop(1.0 / 240)
            sampleBounds()
        }
        runLoop(0.05)
        sampleBounds()
        expect(clip.bounds.minY == limit, "soft wheel reaches the edge")
    }
    runLoop(0.05)
    print("Soft wheel \(towardTop ? "top" : "bottom") overshoot: \(overshoot) pt")
    expect(overshoot == 0 && clip.bounds.minY == limit, "no stretch or spring back at the edge")
}

// 只给隐藏的 AppKit 视图送入本进程生成的滚动帧, 验证整页位移和边缘行为.
func checkLongPage() {
    let frame = NSRect(x: 0, y: 0, width: 320, height: 240)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
    let scroll = NSScrollView(frame: frame)
    let document = EdgeDocument(frame: NSRect(x: 0, y: 0, width: frame.width, height: frame.height + 20_000))
    scroll.verticalScrollElasticity = .allowed
    scroll.documentView = document
    window.contentView = scroll
    defer { window.contentView = nil }
    scroll.layoutSubtreeIfNeeded()
    let clip = scroll.contentView
    // NSView 的默认坐标原点在左下角. 从文档顶部出发, 到底时 y 为 0.
    let travel = document.bounds.height - clip.bounds.height
    clip.scroll(to: CGPoint(x: 0, y: travel))
    expect(clip.bounds.minY == travel && travel == 20_000, "长页从顶部开始")
    var distance = 0.0
    var previous = CGFloat.zero
    var valid = true
    let engine = EventEngine(terminalAt: { _ in false }, postFrame: { frame in
        guard let event = NSEvent(cgEvent: frame), event.scrollingDeltaY < 0,
              event.phase.isEmpty, event.momentumPhase.isEmpty else { valid = false; return }
        distance -= event.scrollingDeltaY
        scroll.scrollWheel(with: event)
        let position = travel - clip.bounds.minY
        if position < previous || position > travel { valid = false }
        previous = position
    })
    engine.preferences.smooth = .soft
    var clock: UInt64 = 1_000_000_000
    for stroke in 0..<8 {
        for tick in 0..<6 {
            let delay: UInt64 = tick > 0 ? 28_000_000 : (stroke == 0 ? 0 : 219_000_000)
            clock += delay
            if delay > 0 { runLoop(Double(delay) / 1e9) }
            let input = notch(20)
            input.timestamp = clock
            if engine.receive(.scrollWheel, input) { valid = false }
        }
        if stroke == 3 { expect(previous > 0 && previous < travel, "途中按预期向下滚动") }
    }
    runLoop(0.75)
    expect(!engine.usesDisplayLink, "连续快拨后及时释放刷新回调")
    expect(valid && abs(distance - 25_233) < 0.01, "长页快拨生成正确的 AppKit 滚动帧")
    expect(previous == travel && clip.bounds.minY == 0, "长页滚到底且不回弹")
    print("长页实测 \(Int(previous))/\(Int(travel)) pt, 累计位移 \(Int(distance)) px")
    engine.clearPending()
}

if checkDisplay { checkLongPage() }

if outputSource != nil {
    var frames: [CGEvent] = []
    let engine = EventEngine(terminalAt: { _ in false }, postFrame: { frames.append($0) })
    engine.preferences.speed = .medium
    engine.preferences.smooth = .normal
    let phase: (CGEvent) -> Int64 = { $0.getIntegerValueField(.scrollWheelEventScrollPhase) }
    let momentum: (CGEvent) -> Int64 = { $0.getIntegerValueField(.scrollWheelEventMomentumPhase) }
    let y: (CGEvent) -> Int64 = { $0.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) }
    for smooth in [Smoothness.normal, .soft] {
        frames.removeAll()
        engine.preferences.smooth = smooth
        expect(!engine.receive(.scrollWheel, notch(82)), "suppress discrete notch during animation")
        runLoop(0.06)
        if checkDisplay { expect(engine.usesDisplayLink, "the display link drives active scrolling") }
        runLoop(0.47)
        let converted = frames.compactMap { NSEvent(cgEvent: $0) }
        print("\(smooth.rawValue): \(frames.count) events")
        expect(frames.count >= 6, "distributed across multiple frames")
        expect(frames.allSatisfy { phase($0) == 0 && momentum($0) == 0 && y($0) != 0 },
               "only wheel deltas, no touch or momentum phase at document edges")
        expect(converted.allSatisfy { $0.phase.isEmpty && $0.momentumPhase.isEmpty },
               "AppKit sees no gestures during drive, deceleration or stop")
        expect(converted.count == frames.count && converted.allSatisfy { $0.hasPreciseScrollingDeltas }, "AppKit sees pixel wheel")
        let target: Int64 = smooth == .soft ? -90 : -60
        expect(frames.map(y).reduce(0, +) == target, "exact total distance")
        expect(abs(converted.map(\.scrollingDeltaY).reduce(0, +) - Double(target)) < 0.01, "AppKit sees correct displacement")
        expect(frames.allSatisfy { y($0) <= 0 && abs(y($0)) < 80 }, "no jump or backward motion")
        expect(frames.allSatisfy { engine.receive(.scrollWheel, $0) }, "own frames never start another animation")
        expect(!engine.usesDisplayLink, "release the display link when motion finishes")
        if smooth == .soft { checkSoftEdge(frames, towardTop: false) }
    }
    frames.removeAll()
    engine.preferences.smooth = .off
    expect(engine.receive(.scrollWheel, notch(82)) && frames.isEmpty, "no posted frames when off")
    engine.preferences.smooth = .normal
    let first = notch(82), second = notch(82)
    first.timestamp = 1_000_000_000
    second.timestamp = 1_040_000_000
    _ = engine.receive(.scrollWheel, first)
    runLoop(0.040)
    _ = engine.receive(.scrollWheel, second)
    runLoop(0.37)
    expect(frames.map(y).reduce(0, +) == -124, "overlapping notches preserve calibrated distance")
    expect(frames.allSatisfy { phase($0) == 0 }, "regular motion stays a continuous wheel")
    frames.removeAll()
    engine.preferences.smooth = .soft
    _ = engine.receive(.scrollWheel, notch(82))
    runLoop(0.06)
    let stopped = frames.count
    expect(engine.receive(.scrollWheel, pixel), "trackpad event passes through")
    for (touch, inertia): (Int64, Int64) in [(1, 0), (2, 0), (4, 0), (0, 1), (0, 2), (0, 3)] {
        let real = pixel.copy()!
        real.setIntegerValueField(.scrollWheelEventScrollPhase, value: touch)
        real.setIntegerValueField(.scrollWheelEventMomentumPhase, value: inertia)
        expect(engine.receive(.scrollWheel, real) && phase(real) == touch && momentum(real) == inertia && y(real) == 5,
               "preserve incoming trackpad gesture and momentum")
    }
    runLoop(0.25)
    expect(stopped > 1 && frames.count == stopped, "touchpad stops smoothing without a synthetic end event")
    frames.removeAll()
    _ = engine.receive(.scrollWheel, notch(82))
    runLoop(0.19)
    let split = frames.count
    let beforeReverse = frames.map(y).reduce(0, +)
    expect(beforeReverse > -90 && beforeReverse < -45, "soft deceleration still in progress at reversal")
    _ = engine.receive(.scrollWheel, notch(-82))
    runLoop(0.55)
    expect(frames.allSatisfy { phase($0) == 0 && momentum($0) == 0 }, "reversing does not open a gesture")
    expect(frames.dropFirst(split).allSatisfy { y($0) > 0 }, "no reverse-direction residue or zero end marker")
    expect(frames.dropFirst(split).map(y).reduce(0, +) == 90, "full soft travel away from the edge")
    checkSoftEdge(Array(frames.dropFirst(split)), towardTop: true)
    engine.clearPending()
}
print("\(checks - failures)/\(checks) checks passed")
exit(failures == 0 ? 0 : 1)
